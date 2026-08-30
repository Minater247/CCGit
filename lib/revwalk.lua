local Date = loadModule("lib.date")
local History = loadModule("lib.history")
local Pathspec = loadModule("lib.pathspec")
local Objects = loadModule("lib.objects")
local Refs = loadModule("lib.refs")
local Regex = loadModule("lib.regex")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")

local Revwalk = {}

function Revwalk.ident(text)
    text = tostring(text or "")
    local name, email, time, zone = text:match("^(.-)%s*<([^>]*)>%s+(%d+)%s+([%+%-]?%d+)$")
    if not name then
        name, email = text:match("^(.-)%s*<([^>]*)>%s*$")
    end
    return {
        name = name or text,
        email = email or "",
        time = tonumber(time) or 0,
        zone = zone or "+0000",
    }
end

local function load_commit(git_dir, oid, cache)
    local cached = cache[oid]
    if cached ~= nil then
        return cached or nil
    end
    local ok, kind, content = pcall(Objects.read_loose, git_dir, oid)
    if not ok or kind ~= "commit" then
        cache[oid] = false
        return nil
    end
    local commit = Objects.parse_commit(content)
    commit.oid = oid
    commit.author_ident = Revwalk.ident(commit.author)
    commit.committer_ident = Revwalk.ident(commit.committer)
    commit.date = commit.committer_ident.time
    local first = commit.message:match("^(.-)\n\n") or commit.message
    commit.subject = (first:gsub("%s*\n%s*", " "):gsub("^%s+", ""):gsub("%s+$", ""))
    cache[oid] = commit
    return commit
end

local function insert_by_date(list, commit)
    local i = 1
    while i <= #list and list[i].date >= commit.date do
        i = i + 1
    end
    table.insert(list, i, commit)
end

local function matches(pattern, text)
    if not pattern then
        return true
    end
    return pattern:find(text or "", 1) ~= nil
end

local function accept(commit, spec)
    local parents = #commit.parents
    if spec.no_merges and parents > 1 then
        return false
    end
    if spec.merges and parents < 2 then
        return false
    end
    if spec.min_parents and parents < spec.min_parents then
        return false
    end
    if spec.max_parents and parents > spec.max_parents then
        return false
    end
    if spec.since and commit.date <= spec.since then
        return false
    end
    if spec["until"] and commit.date > spec["until"] then
        return false
    end
    if spec.author and not matches(spec.author, commit.author) then
        return false
    end
    if spec.committer and not matches(spec.committer, commit.committer) then
        return false
    end
    if spec.grep then
        local hit = matches(spec.grep, commit.message)
        if spec.invert_grep then
            hit = not hit
        end
        if not hit then
            return false
        end
    end
    return true
end

local function tree_paths(git_dir, oid, cache)
    if not oid or oid == "" then
        return {}
    end
    local hit = cache[oid]
    if hit then
        return hit
    end
    local ok, entries = pcall(Tree.to_index, git_dir, oid, "", {})
    entries = ok and entries or {}
    cache[oid] = entries
    return entries
end

local function treesame(git_dir, commit, parent, specs, trees, commits)
    local mine = tree_paths(git_dir, commit.tree, trees)
    local theirs = {}
    if parent then
        local other = load_commit(git_dir, parent, commits)
        theirs = other and tree_paths(git_dir, other.tree, trees) or {}
    end
    local checked = {}
    for path, entry in pairs(mine) do
        if Pathspec.matches(specs, path) then
            checked[path] = true
            local before = theirs[path]
            if not before or before.oid ~= entry.oid then
                return false
            end
        end
    end
    for path, entry in pairs(theirs) do
        if not checked[path] and Pathspec.matches(specs, path) then
            return false
        end
    end
    return true
end

local function touches_paths(git_dir, commit, spec, trees, commits)
    local specs = spec.paths
    if #commit.parents == 0 then
        for path in pairs(tree_paths(git_dir, commit.tree, trees)) do
            if Pathspec.matches(specs, path) then
                return true
            end
        end
        return false
    end
    for _, parent in ipairs(commit.parents) do
        if treesame(git_dir, commit, parent, specs, trees, commits) then
            return false
        end
    end
    return true
end

function Revwalk.walk(git_dir, spec)
    spec = spec or {}
    local cache = spec.cache or {}
    local trees = {}
    local excluded = {}
    local stack = {}
    for _, oid in ipairs(spec.exclude or {}) do
        stack[#stack + 1] = oid
    end
    while #stack > 0 do
        local oid = table.remove(stack)
        if oid and oid ~= "" and not excluded[oid] then
            excluded[oid] = true
            local commit = load_commit(git_dir, oid, cache)
            if commit then
                for _, parent in ipairs(commit.parents) do
                    stack[#stack + 1] = parent
                end
            end
        end
    end
    local list = {}
    local seen = {}
    local function push(oid)
        if not oid or oid == "" or seen[oid] or excluded[oid] then
            return
        end
        local commit = load_commit(git_dir, oid, cache)
        if not commit then
            return
        end
        seen[oid] = true
        insert_by_date(list, commit)
    end
    for _, oid in ipairs(spec.include or {}) do
        push(oid)
    end
    local out = {}
    local skipped = 0
    while #list > 0 do
        local commit = table.remove(list, 1)
        local keep = accept(commit, spec)
        if keep and spec.paths and #spec.paths > 0 then
            keep = touches_paths(git_dir, commit, spec, trees, cache)
        end
        if keep then
            if spec.skip and skipped < spec.skip then
                skipped = skipped + 1
            else
                out[#out + 1] = commit
                if spec.limit and #out >= spec.limit then
                    break
                end
            end
        end
        if spec.first_parent then
            push(commit.parents[1])
        else
            for _, parent in ipairs(commit.parents) do
                push(parent)
            end
        end
    end
    if spec.reverse then
        local reversed = {}
        for i = #out, 1, -1 do
            reversed[#reversed + 1] = out[i]
        end
        return reversed
    end
    return out
end

local function compile(pattern)
    local prog, err = Regex.compile(pattern, { mode = "bre" })
    if not prog then
        error("fatal: command line, '" .. tostring(pattern) .. "': " .. tostring(err), 0)
    end
    return prog
end

local function resolve(git_dir, rev, original)
    local ok, oid = pcall(Revision.resolve_commit, git_dir, rev)
    if not ok or not oid or oid == "" then
        error("fatal: ambiguous argument '" .. tostring(original) .. "': unknown revision or path not in the working tree.\n" ..
            "Use '--' to separate paths from revisions, like this:\n" ..
            "'git <command> [<revision>...] -- [<file>...]'", 0)
    end
    return oid
end

function Revwalk.add_rev(git_dir, arg, include, exclude)
    if arg:sub(1, 1) == "^" then
        exclude[#exclude + 1] = resolve(git_dir, arg:sub(2), arg)
        return
    end
    local left, dots, right = arg:match("^(.-)(%.%.%.?)(.*)$")
    if dots then
        local a = resolve(git_dir, left ~= "" and left or "HEAD", arg)
        local b = resolve(git_dir, right ~= "" and right or "HEAD", arg)
        if dots == ".." then
            exclude[#exclude + 1] = a
            include[#include + 1] = b
        else
            include[#include + 1] = a
            include[#include + 1] = b
            local base = History.merge_base(git_dir, a, b)
            if base then
                exclude[#exclude + 1] = base
            end
        end
        return
    end
    include[#include + 1] = resolve(git_dir, arg, arg)
end

function Revwalk.refs_under(git_dir, prefix, out)
    for _, ref in ipairs(Refs.collect(git_dir)) do
        if ref.name:sub(1, #prefix) == prefix then
            local ok, oid = pcall(Revision.resolve_commit, git_dir, ref.name)
            if ok and oid and oid ~= "" then
                out[#out + 1] = oid
            end
        end
    end
    return out
end

function Revwalk.option(spec, git_dir, arg, next_arg, include, exclude)
    local inline = arg:match("^%-%-[%w%-]+=(.*)$")
    local flag = inline and arg:match("^(%-%-[%w%-]+)=") or arg
    local function value(name)
        if inline then
            return inline, 0
        end
        if next_arg == nil then
            error("error: switch `" .. name .. "' requires a value", 0)
        end
        return next_arg, 1
    end
    if flag == "--all" then
        Revwalk.refs_under(git_dir, "refs/", include)
        local head = Refs.head_oid(git_dir)
        if head and head ~= "" then
            include[#include + 1] = head
        end
        return 0
    elseif flag == "--branches" then
        Revwalk.refs_under(git_dir, "refs/heads/", include)
        return 0
    elseif flag == "--tags" then
        Revwalk.refs_under(git_dir, "refs/tags/", include)
        return 0
    elseif flag == "--remotes" then
        Revwalk.refs_under(git_dir, "refs/remotes/", include)
        return 0
    elseif flag == "--not" then
        spec.negate = not spec.negate
        return 0
    elseif flag == "--no-merges" then
        spec.no_merges = true
        return 0
    elseif flag == "--merges" then
        spec.merges = true
        return 0
    elseif flag == "--min-parents" then
        local v, used = value("min-parents")
        spec.min_parents = tonumber(v)
        return used
    elseif flag == "--max-parents" then
        local v, used = value("max-parents")
        spec.max_parents = tonumber(v)
        return used
    elseif flag == "--first-parent" then
        spec.first_parent = true
        return 0
    elseif flag == "--reverse" then
        spec.reverse = true
        return 0
    elseif flag == "--since" or flag == "--after" then
        local v, used = value("since")
        spec.since = Date.parse(v)
        return used
    elseif flag == "--until" or flag == "--before" then
        local v, used = value("until")
        spec["until"] = Date.parse(v)
        return used
    elseif flag == "--author" then
        local v, used = value("author")
        spec.author = compile(v)
        return used
    elseif flag == "--committer" then
        local v, used = value("committer")
        spec.committer = compile(v)
        return used
    elseif flag == "--grep" then
        local v, used = value("grep")
        spec.grep = compile(v)
        return used
    elseif flag == "--invert-grep" then
        spec.invert_grep = true
        return 0
    elseif flag == "--skip" then
        local v, used = value("skip")
        spec.skip = tonumber(v)
        return used
    elseif flag == "--max-count" then
        local v, used = value("max-count")
        spec.limit = tonumber(v)
        return used
    elseif arg == "-n" then
        spec.limit = tonumber(next_arg)
        return 1
    elseif arg:match("^%-n%d+$") then
        spec.limit = tonumber(arg:sub(3))
        return 0
    elseif arg:match("^%-%d+$") then
        spec.limit = tonumber(arg:sub(2))
        return 0
    end
    return nil
end

return Revwalk
