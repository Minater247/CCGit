local ConfigStore = loadModule("lib.config_store")
local Color = loadModule("lib.color")
local FS = loadModule("lib.fs")
local History = loadModule("lib.history")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Util = loadModule("lib.util")

local Branch = {}

local function commit_subject(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        return ""
    end
    return Objects.parse_commit(content).message:match("([^\n]+)") or ""
end

local function glob_match(text, pattern, ignore_case)
    if ignore_case then
        text = text:lower()
        pattern = pattern:lower()
    end
    local lua = "^" .. pattern:gsub("([%%%^%$%(%)%.%+%-%[%]])", "%%%1"):gsub("%*", ".*"):gsub("%?", ".") .. "$"
    return text:match(lua) ~= nil
end

local function collect_branch_rows(git_dir, include_local, include_remote)
    local rows = {}
    local current = Refs.current_branch(git_dir)
    if include_local then
        local dir = FS.path_join(git_dir, "refs", "heads")
        if FS.exists(dir) then
            for _, name in ipairs(FS.list(dir)) do
                rows[#rows + 1] = {
                    name = name,
                    short = name,
                    ref = "refs/heads/" .. name,
                    oid = Util.trim_newline(FS.read_file(FS.path_join(dir, name))),
                    current = name == current,
                    remote = false,
                }
            end
        end
    end
    if include_remote then
        local function walk(prefix, short_prefix)
            local dir = FS.path_join(git_dir, prefix)
            if not FS.exists(dir) then
                return
            end
            for _, name in ipairs(FS.list(dir)) do
                local rel = prefix .. "/" .. name
                local short = short_prefix == "" and name or (short_prefix .. "/" .. name)
                local full = FS.path_join(git_dir, rel)
                if FS.isDir(full) then
                    walk(rel, short)
                else
                    rows[#rows + 1] = {
                        name = short,
                        short = short,
                        ref = rel,
                        oid = Util.trim_newline(FS.read_file(full)),
                        current = false,
                        remote = true,
                    }
                end
            end
        end
        walk("refs/remotes", "")
    end
    return rows
end

local function branch_format_value(row, atom, abbrev)
    if atom == "refname" then
        return row.ref
    elseif atom == "refname:short" then
        return row.short
    elseif atom == "objectname" then
        return row.oid
    elseif atom == "objectname:short" then
        return row.oid:sub(1, abbrev or 7)
    elseif atom == "HEAD" then
        return row.current and "*" or " "
    end
    return ""
end

local function branch_format_line(format, row, abbrev)
    return (format:gsub("%%%(([^%)]+)%)", function(atom)
        return branch_format_value(row, atom, abbrev)
    end))
end

function Branch.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local opts = {
        action = "list",
        all = false,
        remotes = false,
        verbose = 0,
        quiet = false,
        force = false,
        list = false,
        ignore_case = false,
        abbrev = 7,
        format = nil,
        sort = "refname",
        omit_empty = false,
        color = nil,
        column = false,
        contains = nil,
        no_contains = nil,
        merged = nil,
        no_merged = nil,
        points_at = nil,
        track = false,
        create_reflog = nil,
        upstream = nil,
        unset_upstream = false,
        values = {},
    }
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "--show-current" then
            print(Refs.current_branch(git_dir) or "")
            return
        elseif arg == "-a" or arg == "--all" then
            opts.all = true
        elseif arg == "-r" or arg == "--remotes" then
            opts.remotes = true
        elseif arg == "-v" or arg == "--verbose" then
            opts.verbose = opts.verbose + 1
        elseif arg == "-vv" then
            opts.verbose = opts.verbose + 2
        elseif arg == "-q" or arg == "--quiet" then
            opts.quiet = true
        elseif arg == "-f" or arg == "--force" then
            opts.force = true
        elseif arg == "-l" or arg == "--list" then
            opts.list = true
        elseif arg == "-i" or arg == "--ignore-case" then
            opts.ignore_case = true
        elseif arg == "-d" or arg == "--delete" then
            opts.action = "delete"
        elseif arg == "-D" then
            opts.action = "delete"
            opts.force = true
        elseif arg == "-m" or arg == "--move" then
            opts.action = "move"
        elseif arg == "-M" then
            opts.action = "move"
            opts.force = true
        elseif arg == "-c" or arg == "--copy" then
            opts.action = "copy"
        elseif arg == "-C" then
            opts.action = "copy"
            opts.force = true
        elseif arg == "-t" or arg:match("^%-%-track") then
            opts.track = true
        elseif arg == "-u" or arg == "--set-upstream-to" then
            opts.upstream = args[i + 1]
            i = i + 1
        elseif arg:match("^%-%-set%-upstream%-to=") then
            opts.upstream = arg:match("=(.+)$")
        elseif arg == "--unset-upstream" then
            opts.unset_upstream = true
        elseif arg == "--contains" then
            opts.contains = Revision.resolve(git_dir, args[i + 1] or "HEAD")
            i = i + 1
        elseif arg:match("^%-%-contains=") then
            opts.contains = Revision.resolve(git_dir, arg:match("=(.+)$"))
        elseif arg == "--no-contains" then
            opts.no_contains = Revision.resolve(git_dir, args[i + 1] or "HEAD")
            i = i + 1
        elseif arg:match("^%-%-no%-contains=") then
            opts.no_contains = Revision.resolve(git_dir, arg:match("=(.+)$"))
        elseif arg == "--merged" then
            opts.merged = Revision.resolve(git_dir, args[i + 1] or "HEAD")
            if args[i + 1] and args[i + 1]:sub(1, 1) ~= "-" then i = i + 1 end
        elseif arg:match("^%-%-merged=") then
            opts.merged = Revision.resolve(git_dir, arg:match("=(.+)$"))
        elseif arg == "--no-merged" then
            opts.no_merged = Revision.resolve(git_dir, args[i + 1] or "HEAD")
            if args[i + 1] and args[i + 1]:sub(1, 1) ~= "-" then i = i + 1 end
        elseif arg:match("^%-%-no%-merged=") then
            opts.no_merged = Revision.resolve(git_dir, arg:match("=(.+)$"))
        elseif arg == "--points-at" then
            opts.points_at = Revision.resolve(git_dir, args[i + 1] or "HEAD")
            i = i + 1
        elseif arg:match("^%-%-points%-at=") then
            opts.points_at = Revision.resolve(git_dir, arg:match("=(.+)$"))
        elseif arg == "--format" then
            opts.format = args[i + 1]
            i = i + 1
        elseif arg:match("^%-%-format=") then
            opts.format = arg:match("=(.+)$")
        elseif arg == "--sort" then
            opts.sort = args[i + 1] or opts.sort
            i = i + 1
        elseif arg:match("^%-%-sort=") then
            opts.sort = arg:match("=(.+)$")
        elseif arg == "--abbrev" then
            opts.abbrev = tonumber(args[i + 1]) or opts.abbrev
            i = i + 1
        elseif arg:match("^%-%-abbrev=") then
            opts.abbrev = tonumber(arg:match("=(%d+)$")) or opts.abbrev
        elseif arg == "--no-abbrev" then
            opts.abbrev = 40
        elseif arg == "--omit-empty" then
            opts.omit_empty = true
        elseif arg == "--color" then
            opts.color = "always"
        elseif arg == "--no-color" then
            opts.color = "never"
        elseif arg:match("^%-%-color=") then
            opts.color = arg:match("=(.+)$")
        elseif arg:match("^%-%-column") then
            opts.column = true
        elseif arg == "--no-column" then
            opts.column = false
        elseif arg == "--create-reflog" then
            opts.create_reflog = true
        elseif arg == "--no-create-reflog" then
            opts.create_reflog = false
        elseif arg == "--recurse-submodules" or arg == "--no-recurse-submodules" then
            opts.recurse_submodules = arg == "--recurse-submodules"
        elseif arg == "--edit-description" or arg == "--no-edit-description" then
            error("branch description editing requires an external editor, which is not available in CraftOS")
        elseif arg:sub(1, 1) ~= "-" then
            opts.values[#opts.values + 1] = arg
        end
        i = i + 1
    end

    local current = Refs.current_branch(git_dir)
    if opts.upstream then
        local branch = opts.values[1] or current
        if not branch then error("could not set upstream for detached HEAD") end
        local remote_name, merge_name = opts.upstream:match("^([^/]+)/(.+)$")
        remote_name = remote_name or "."
        merge_name = merge_name or opts.upstream
        ConfigStore.branch_set(git_dir, branch, "remote", remote_name)
        ConfigStore.branch_set(git_dir, branch, "merge", "refs/heads/" .. merge_name)
        if not opts.quiet then
            print("branch '" .. branch .. "' set up to track '" .. opts.upstream .. "'.")
        end
        return
    end

    if opts.unset_upstream then
        local branch = opts.values[1] or current
        if not branch then error("could not unset upstream for detached HEAD") end
        ConfigStore.branch_unset_upstream(git_dir, branch)
        return
    end

    if opts.action == "delete" then
        if #opts.values == 0 then error("branch delete requires a branch name") end
        local head = Refs.head_oid(git_dir)
        for _, name in ipairs(opts.values) do
            if not opts.remotes and name == current then
                error("error: Cannot delete branch '" .. name .. "' checked out", 0)
            end
            local ref = (opts.remotes and "refs/remotes/" or "refs/heads/") .. name
            Refs.assert_name(ref)
            local oid = Refs.read(git_dir, ref)
            if not oid then
                error("error: branch '" .. name .. "' not found", 0)
            end
            if not opts.force and head and head ~= "" and not History.is_ancestor(git_dir, oid, head) then
                error("error: The branch '" .. name .. "' is not fully merged.", 0)
            end
            Refs.delete(git_dir, ref)
            if not opts.quiet then
                print("Deleted branch " .. name)
            end
        end
        return
    end

    if opts.action == "move" or opts.action == "copy" then
        local old_name, new_name
        if #opts.values == 1 then
            old_name, new_name = current, opts.values[1]
        else
            old_name, new_name = opts.values[1], opts.values[2]
        end
        if not old_name or not new_name then error("branch " .. opts.action .. " requires a branch name") end
        Refs.assert_name("refs/heads/" .. old_name)
        Refs.assert_name("refs/heads/" .. new_name)
        local old_path = FS.path_join(git_dir, "refs/heads", old_name)
        local new_path = FS.path_join(git_dir, "refs/heads", new_name)
        if FS.exists(new_path) and not opts.force then
            error("branch named '" .. new_name .. "' already exists")
        end
        local old_oid = Util.trim_newline(FS.read_file(old_path))
        Refs.write(git_dir, "refs/heads/" .. new_name, old_oid, "Branch: " .. opts.action .. " " .. old_name .. " to " .. new_name)
        if opts.action == "move" then
            FS.delete(old_path)
            local old_log = FS.path_join(git_dir, "logs", "refs", "heads", old_name)
            local new_log = FS.path_join(git_dir, "logs", "refs", "heads", new_name)
            if FS.exists(old_log) then
                FS.write_file(new_log, FS.read_file(old_log))
                FS.delete(old_log)
            end
            if current == old_name then
                FS.write_file(FS.path_join(git_dir, "HEAD"), "ref: refs/heads/" .. new_name .. "\n")
            end
        end
        return
    end

    local should_list = #opts.values == 0 or opts.list or opts.all or opts.remotes or opts.contains or opts.no_contains or opts.merged or opts.no_merged or opts.points_at or opts.format
    if not should_list then
        local name = opts.values[1]
        Refs.assert_name("refs/heads/" .. name)
        local start = Revision.resolve_commit(git_dir, opts.values[2] or "HEAD")
        local path = FS.path_join(git_dir, "refs", "heads", name)
        if FS.exists(path) and not opts.force then
            error("fatal: a branch named '" .. name .. "' already exists", 0)
        end
        if opts.create_reflog == false then
            FS.write_file(path, start .. "\n")
        else
            Refs.write(git_dir, "refs/heads/" .. name, start, "branch: Created from " .. (opts.values[2] or "HEAD"))
            if opts.create_reflog == true and not FS.exists(FS.path_join(git_dir, "logs", "refs", "heads", name)) then
                FS.write_file(FS.path_join(git_dir, "logs", "refs", "heads", name), "")
            end
        end
        if opts.track then
            ConfigStore.branch_set(git_dir, name, "remote", ".")
            ConfigStore.branch_set(git_dir, name, "merge", "refs/heads/" .. name)
        end
        return
    end

    local rows = collect_branch_rows(git_dir, not opts.remotes or opts.all, opts.remotes or opts.all)
    local filtered = {}
    for _, row in ipairs(rows) do
        local include = true
        for _, pattern in ipairs(opts.values) do
            include = include and glob_match(row.short, pattern, opts.ignore_case)
        end
        if opts.contains then
            include = include and History.is_ancestor(git_dir, opts.contains, row.oid)
        end
        if opts.no_contains then
            include = include and not History.is_ancestor(git_dir, opts.no_contains, row.oid)
        end
        if opts.merged then
            include = include and History.is_ancestor(git_dir, row.oid, opts.merged)
        end
        if opts.no_merged then
            include = include and not History.is_ancestor(git_dir, row.oid, opts.no_merged)
        end
        if opts.points_at then
            include = include and row.oid == opts.points_at
        end
        if include then
            filtered[#filtered + 1] = row
        end
    end
    table.sort(filtered, function(a, b)
        if opts.sort == "-refname" then
            return a.ref > b.ref
        end
        if opts.sort == "objectname" then
            if a.oid == b.oid then return a.ref < b.ref end
            return a.oid < b.oid
        end
        return a.ref < b.ref
    end)
    local use_color = Color.enabled(git_dir, "branch", opts.color)
    for _, row in ipairs(filtered) do
        local line
        if opts.format then
            line = branch_format_line(opts.format, row, opts.abbrev)
        elseif opts.verbose > 0 then
            line = (row.current and "* " or "  ") .. row.short .. " " .. row.oid:sub(1, opts.abbrev) .. " " .. commit_subject(git_dir, row.oid)
        else
            line = (row.current and "* " or "  ") .. row.short
        end
        if not (opts.omit_empty and line == "") then
            if row.current then
                Color.print(use_color, "branch_current", line)
            elseif row.remote then
                Color.print(use_color, "branch_remote", line)
            else
                print(line)
            end
        end
    end
end

function Branch.cli(argv, env)
    return Branch.run(argv, env.cwd)
end

return Branch
