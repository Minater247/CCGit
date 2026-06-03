local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Util = loadModule("lib.util")

local Reflog = {}

local function read_reflog_entries(git_dir, ref)
    local path = FS.path_join(git_dir, "logs", ref)
    local entries = {}
    if not FS.exists(path) then
        return entries
    end
    for _, line in ipairs(Util.split_lines(FS.read_file(path))) do
        local old_oid, new_oid, rest = line:match("^(%x+) (%x+) (.+)$")
        if old_oid and new_oid then
            local timestamp = tonumber(rest:match(" (%d+) [%+%-]%d%d%d%d\t") or rest:match(" (%d+) [%+%-]%d%d%d%d$")) or 0
            local message = rest:match("\t(.*)$") or ""
            entries[#entries + 1] = { old = old_oid, new = new_oid, message = message, timestamp = timestamp, raw = line }
        end
    end
    return entries
end

local function write_reflog_entries(git_dir, ref, entries)
    local rows = {}
    for _, entry in ipairs(entries) do
        rows[#rows + 1] = entry.raw
    end
    FS.write_file(FS.path_join(git_dir, "logs", ref), table.concat(rows, "\n") .. (#rows > 0 and "\n" or ""))
end

local function collect_reflog_refs(git_dir)
    local refs = {}
    local function walk(prefix)
        local dir = FS.path_join(git_dir, "logs", prefix)
        if not FS.exists(dir) then
            return
        end
        for _, name in ipairs(FS.list(dir)) do
            local rel = prefix == "" and name or (prefix .. "/" .. name)
            local full = FS.path_join(git_dir, "logs", rel)
            if FS.isDir(full) then
                walk(rel)
            else
                refs[#refs + 1] = rel
            end
        end
    end
    walk("")
    table.sort(refs)
    return refs
end

local function parse_expiry_time(value)
    value = tostring(value or "90.days.ago")
    if value == "never" then
        return -math.huge
    end
    if value == "all" then
        return math.huge
    end
    local now = os.time()
    if value == "now" then
        return now
    end
    local number, unit = value:match("^(%d+)%.?([A-Za-z]+)%.ago$")
    if not number then
        number, unit = value:match("^(%d+)%s+([A-Za-z]+)%s+ago$")
    end
    if number then
        number = tonumber(number)
        unit = unit:lower():gsub("s$", "")
        local seconds = ({
            second = 1,
            minute = 60,
            hour = 3600,
            day = 86400,
            week = 604800,
            month = 2592000,
            year = 31536000,
        })[unit]
        if seconds then
            return now - number * seconds
        end
    end
    local timestamp = tonumber(value)
    if timestamp then
        return timestamp
    end
    return now - 90 * 86400
end

local function reachable_oids(git_dir)
    local reachable = {}
    local function mark(oid)
        if not oid or oid == "" or reachable[oid] then
            return
        end
        reachable[oid] = true
        local ok, kind, content = pcall(function()
            local k, c = Objects.read_loose(git_dir, oid)
            return k, c
        end)
        if not ok then
            return
        end
        if kind == "commit" then
            local commit = Objects.parse_commit(content)
            mark(commit.tree)
            for _, parent in ipairs(commit.parents) do
                mark(parent)
            end
        elseif kind == "tree" then
            for _, entry in ipairs(Objects.parse_tree(content)) do
                mark(entry.oid)
            end
        end
    end
    local head = Refs.head_oid(git_dir)
    if head and head ~= "" then
        mark(head)
    end
    for _, ref in ipairs(Refs.collect(git_dir)) do
        mark(ref.oid)
    end
    return reachable
end

local function expire_reflog(git_dir, ref, opts)
    local entries = read_reflog_entries(git_dir, ref)
    local kept = {}
    local reachable = opts.reachable
    for _, entry in ipairs(entries) do
        local expire_cutoff = opts.expire
        if not reachable[entry.new] then
            expire_cutoff = opts.expire_unreachable
        end
        local remove = expire_cutoff == math.huge or (expire_cutoff ~= -math.huge and entry.timestamp > 0 and entry.timestamp <= expire_cutoff)
        if remove then
            if opts.verbose then
                print("prune " .. entry.new:sub(1, 7) .. " " .. ref .. ": " .. entry.message)
            end
        else
            kept[#kept + 1] = entry
        end
    end
    if opts.rewrite then
        for i = 2, #kept do
            kept[i].old = kept[i - 1].new
            kept[i].raw = kept[i].raw:gsub("^%x+", kept[i].old)
        end
    end
    if not opts.dry_run then
        write_reflog_entries(git_dir, ref, kept)
        if opts.updateref and #kept > 0 and ref ~= "HEAD" then
            FS.write_file(FS.path_join(git_dir, ref), kept[#kept].new .. "\n")
        end
    end
end

function Reflog.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local sub = args[1]
    local ref = "HEAD"
    if sub == "list" then
        for _, name in ipairs(collect_reflog_refs(git_dir)) do
            print(name)
        end
        return
    elseif sub == "show" then
        ref = args[2] or "HEAD"
    elseif sub == "delete" then
        local rewrite = false
        local updateref = false
        local dry_run = false
        local verbose = false
        local specs = {}
        for i = 2, #args do
            local arg = args[i]
            if arg == "--rewrite" then
                rewrite = true
            elseif arg == "--updateref" then
                updateref = true
            elseif arg == "--dry-run" or arg == "-n" then
                dry_run = true
            elseif arg == "--verbose" then
                verbose = true
            elseif arg:sub(1, 1) ~= "-" then
                specs[#specs + 1] = arg
            end
        end
        if #specs == 0 then error("usage: git reflog delete <ref>@{<n>}") end
        for _, spec in ipairs(specs) do
            local name, index = spec:match("^(.+)@{%s*(%d+)%s*}$")
            ref = name or "HEAD"
            index = tonumber(index)
            local entries = read_reflog_entries(git_dir, ref)
            local physical = #entries - index
            if entries[physical] then
                if verbose then
                    print("would remove " .. ref .. "@{" .. tostring(index) .. "}")
                end
                if not dry_run then
                    table.remove(entries, physical)
                    if rewrite then
                        for j = 2, #entries do
                            entries[j].old = entries[j - 1].new
                            entries[j].raw = entries[j].raw:gsub("^%x+", entries[j].old)
                        end
                    end
                    write_reflog_entries(git_dir, ref, entries)
                    if updateref and #entries > 0 and ref ~= "HEAD" then
                        FS.write_file(FS.path_join(git_dir, ref), entries[#entries].new .. "\n")
                    end
                end
            end
        end
        return
    elseif sub == "expire" then
        local opts = {
            expire = parse_expiry_time("90.days.ago"),
            expire_unreachable = parse_expiry_time("30.days.ago"),
            rewrite = false,
            updateref = false,
            dry_run = false,
            verbose = false,
            all = false,
            refs = {},
        }
        local i = 2
        while i <= #args do
            local arg = args[i]
            if arg == "--expire" then
                opts.expire = parse_expiry_time(args[i + 1])
                i = i + 1
            elseif arg:match("^%-%-expire=") then
                opts.expire = parse_expiry_time(arg:match("=(.+)$"))
            elseif arg == "--expire-unreachable" then
                opts.expire_unreachable = parse_expiry_time(args[i + 1])
                i = i + 1
            elseif arg:match("^%-%-expire%-unreachable=") then
                opts.expire_unreachable = parse_expiry_time(arg:match("=(.+)$"))
            elseif arg == "--rewrite" then
                opts.rewrite = true
            elseif arg == "--updateref" then
                opts.updateref = true
            elseif arg == "--stale-fix" then
                opts.stale_fix = true
            elseif arg == "--dry-run" or arg == "-n" then
                opts.dry_run = true
            elseif arg == "--verbose" then
                opts.verbose = true
            elseif arg == "--all" then
                opts.all = true
            elseif arg == "--single-worktree" then
                opts.single_worktree = true
            elseif arg:sub(1, 1) ~= "-" then
                opts.refs[#opts.refs + 1] = arg
            end
            i = i + 1
        end
        opts.reachable = reachable_oids(git_dir)
        local refs = opts.all and collect_reflog_refs(git_dir) or opts.refs
        if #refs == 0 then
            refs = { "HEAD" }
        end
        for _, name in ipairs(refs) do
            expire_reflog(git_dir, name, opts)
        end
        return
    elseif sub == "drop" then
        local all = false
        local refs = {}
        for i = 2, #args do
            if args[i] == "--all" then
                all = true
            elseif args[i] ~= "--single-worktree" then
                refs[#refs + 1] = args[i]
            end
        end
        if all then
            refs = collect_reflog_refs(git_dir)
        end
        if #refs == 0 then refs = { "HEAD" } end
        for _, name in ipairs(refs) do
            FS.delete(FS.path_join(git_dir, "logs", name))
        end
        return
    elseif sub == "exists" then
        ref = args[2] or "HEAD"
        if not FS.exists(FS.path_join(git_dir, "logs", ref)) then
            error("reflog does not exist: " .. ref)
        end
        return
    elseif sub and sub:sub(1, 1) ~= "-" then
        ref = sub
    end
    local entries = read_reflog_entries(git_dir, ref)
    for i = #entries, 1, -1 do
        local entry = entries[i]
        local selector = #entries - i
        print(entry.new:sub(1, 7) .. " " .. ref .. "@{" .. tostring(selector) .. "}: " .. entry.message)
    end
end

function Reflog.cli(argv, env)
    Reflog.run(argv, env.cwd)
end

return Reflog
