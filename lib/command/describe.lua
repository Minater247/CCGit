local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Util = loadModule("lib.util")
local WorktreeState = loadModule("lib.worktree_state")

local Describe = {}

local function glob_match(text, pattern)
    local lua = "^" .. pattern:gsub("([%%%^%$%(%)%.%+%-%[%]])", "%%%1"):gsub("%*", ".*"):gsub("%?", ".") .. "$"
    return text:match(lua) ~= nil
end

local function peel(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    while kind == "tag" do
        local tag = Objects.parse_tag(content)
        if not tag.object then
            return oid, kind
        end
        oid = tag.object
        kind, content = Objects.read_loose(git_dir, oid)
    end
    return oid, kind
end

local function tagger_date(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "tag" then
        return 0
    end
    return tonumber((Objects.parse_tag(content).tagger or ""):match("(%d+) [%+%-]%d%d%d%d$")) or 0
end

local function commit_names(git_dir, opts)
    local names = {}
    local unannotated = 0
    local refs = Refs.collect(git_dir)
    table.sort(refs, function(a, b)
        return a.name < b.name
    end)
    for _, ref in ipairs(refs) do
        local tag_name = ref.name:match("^refs/tags/(.+)$")
        local display
        if opts.all then
            display = ref.name:gsub("^refs/heads/", "heads/"):gsub("^refs/remotes/", "remotes/")
        elseif tag_name then
            display = tag_name
        end
        local short = tag_name or display
        if display then
            local keep = #opts.match == 0
            for _, pattern in ipairs(opts.match) do
                if glob_match(short, pattern) then
                    keep = true
                end
            end
            for _, pattern in ipairs(opts.exclude) do
                if glob_match(short, pattern) then
                    keep = false
                end
            end
            if keep then
                local ok, kind = pcall(Objects.read_loose, git_dir, ref.oid)
                local prio = (ok and kind == "tag") and 2 or 1
                if not tag_name and not opts.all then
                    prio = 0
                end
                if prio == 1 and not (opts.tags or opts.all) then
                    unannotated = unannotated + 1
                elseif prio > 0 then
                    local peeled = select(1, peel(git_dir, ref.oid))
                    local current = names[peeled]
                    local replace = not current or current.prio < prio
                    if not replace and current.prio == 2 and prio == 2 then
                        replace = tagger_date(git_dir, ref.oid) > current.date
                    end
                    if replace then
                        names[peeled] = { name = display, prio = prio, date = tagger_date(git_dir, ref.oid) }
                    end
                end
            end
        end
    end
    return names, unannotated
end

local function commit_date(content)
    return tonumber((content:match("\ncommitter [^\n]* (%d+) [%+%-]%d%d%d%d")) or 0) or 0
end

local function insert_by_date(queue, item)
    local at = #queue + 1
    for i = 1, #queue do
        if queue[i].date < item.date then
            at = i
            break
        end
    end
    table.insert(queue, at, item)
end

local function is_dirty(repo, git_dir)
    local index = Objects.read_index(git_dir)
    local index_modified = WorktreeState.index_modified(git_dir)
    for path, entry in pairs(index) do
        local full = FS.path_join(repo, path)
        if not FS.exists(full) or FS.isDir(full) then
            return true
        end
        if WorktreeState.changed(repo, path, entry, index_modified) then
            return true
        end
    end
    return false
end

local function parse_args(args)
    local opts = { match = {}, exclude = {}, abbrev = 7, candidates = 10, values = {} }
    local i = 1
    local function value(inline, name)
        if inline then
            return inline
        end
        i = i + 1
        if args[i] == nil then
            error("fatal: option '" .. name .. "' requires a value", 0)
        end
        return args[i]
    end
    while i <= #args do
        local arg = args[i]
        local inline = arg:match("^%-%-[%w%-]+=(.*)$")
        local flag = inline and arg:match("^(%-%-[%w%-]+)=") or arg
        if arg == "--" then
            for j = i + 1, #args do
                opts.values[#opts.values + 1] = args[j]
            end
            break
        elseif flag == "--always" then
            opts.always = true
        elseif flag == "--tags" then
            opts.tags = true
        elseif flag == "--all" then
            opts.all = true
        elseif flag == "--long" then
            opts.long = true
        elseif flag == "--first-parent" then
            opts.first_parent = true
        elseif flag == "--exact-match" then
            opts.candidates = 0
        elseif flag == "--dirty" then
            opts.dirty = inline or "-dirty"
        elseif flag == "--broken" then
            opts.broken = inline or "-broken"
        elseif flag == "--abbrev" then
            opts.abbrev = tonumber(value(inline, "abbrev")) or 7
        elseif flag == "--candidates" then
            opts.candidates = tonumber(value(inline, "candidates")) or 10
        elseif flag == "--match" then
            opts.match[#opts.match + 1] = value(inline, "match")
        elseif flag == "--exclude" then
            opts.exclude[#opts.exclude + 1] = value(inline, "exclude")
        elseif arg:sub(1, 1) ~= "-" then
            opts.values[#opts.values + 1] = arg
        end
        i = i + 1
    end
    return opts
end

local function suffix(oid, opts)
    if opts.abbrev == 0 then
        return ""
    end
    return "-g" .. oid:sub(1, opts.abbrev)
end

local function search(git_dir, target, names, opts)
    local candidates = {}
    local flags = {}
    local seen = { [target] = true }
    local queue = {}
    local seen_commits = 0
    local annotated = 0
    local gave_up
    local function read_commit(oid)
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "commit" then
            return nil
        end
        return content
    end
    local function push_parents(current)
        local parents = Objects.parse_commit(current.content).parents
        local within = flags[current.oid] or {}
        for order, parent in ipairs(parents) do
            if not opts.first_parent or order == 1 then
                local content = read_commit(parent)
                if content then
                    if not seen[parent] then
                        seen[parent] = true
                        insert_by_date(queue, { oid = parent, date = commit_date(content), content = content })
                    end
                    local inherited = flags[parent] or {}
                    for index in pairs(within) do
                        inherited[index] = true
                    end
                    flags[parent] = inherited
                end
            end
        end
    end
    local head_content = read_commit(target)
    if not head_content then
        return nil
    end
    queue[1] = { oid = target, date = commit_date(head_content), content = head_content }
    while #queue > 0 do
        local current = table.remove(queue, 1)
        seen_commits = seen_commits + 1
        local name = names[current.oid]
        if name then
            if #candidates >= opts.candidates then
                gave_up = current
                break
            end
            local index = #candidates + 1
            candidates[index] = { name = name.name, depth = seen_commits - 1, order = index, index = index }
            flags[current.oid] = flags[current.oid] or {}
            flags[current.oid][index] = true
            if name.prio == 2 then
                annotated = annotated + 1
            end
        end
        local within = flags[current.oid] or {}
        for index, candidate in ipairs(candidates) do
            if not within[index] then
                candidate.depth = candidate.depth + 1
            end
        end
        push_parents(current)
        if annotated > 0 and #queue == 0 then
            break
        end
    end
    table.sort(candidates, function(a, b)
        if a.depth ~= b.depth then
            return a.depth < b.depth
        end
        return a.order < b.order
    end)
    local best = candidates[1]
    if not best then
        return nil
    end
    if gave_up then
        insert_by_date(queue, gave_up)
    end
    while #queue > 0 do
        local current = table.remove(queue, 1)
        local within = flags[current.oid] or {}
        if within[best.index] then
            local all_within = true
            for _, item in ipairs(queue) do
                if not (flags[item.oid] or {})[best.index] then
                    all_within = false
                    break
                end
            end
            if all_within then
                break
            end
        else
            best.depth = best.depth + 1
        end
        push_parents(current)
    end
    return best
end

function Describe.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_args(args)
    local rev = opts.values[1] or "HEAD"
    local oid = Revision.resolve_commit(git_dir, rev)
    local mark = ""
    if opts.dirty and is_dirty(repo, git_dir) then
        mark = opts.dirty
    end

    local names, unannotated = commit_names(git_dir, opts)
    local exact = names[oid]
    if exact and not opts.long then
        print(exact.name .. mark)
        return
    end
    if exact then
        print(exact.name .. "-0" .. suffix(oid, opts) .. mark)
        return
    end
    if opts.candidates == 0 then
        error("fatal: no tag exactly matches '" .. oid .. "'", 0)
    end

    local best = search(git_dir, oid, names, opts)
    if best then
        if opts.abbrev == 0 then
            print(best.name .. mark)
        else
            print(best.name .. "-" .. tostring(best.depth) .. suffix(oid, opts) .. mark)
        end
        return
    end
    if opts.always then
        print(oid:sub(1, opts.abbrev == 0 and 7 or opts.abbrev) .. mark)
        return
    end
    if unannotated > 0 then
        error("fatal: No annotated tags can describe '" .. oid .. "'.\n"
            .. "However, there were unannotated tags: try --tags.", 0)
    end
    error("fatal: No tags can describe '" .. oid .. "'.\n"
        .. "Try --always, or create some tags.", 0)
end

function Describe.cli(argv, env)
    return Describe.run(argv, env.cwd)
end

return Describe
