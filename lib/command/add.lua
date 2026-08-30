local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Worktree = loadModule("lib.worktree")

local Add = {}

local function parse_args(paths)
    local opts = { dry_run = false, update = false, force = false, all = false, values = {} }
    local i = 1
    while i <= #paths do
        local arg = paths[i]
        if arg == "--" then
            for j = i + 1, #paths do
                opts.values[#opts.values + 1] = paths[j]
            end
            break
        elseif arg == "-A" or arg == "--all" or arg == "--no-ignore-removal" then
            opts.all = true
        elseif arg == "-n" or arg == "--dry-run" then
            opts.dry_run = true
        elseif arg == "-u" or arg == "--update" then
            opts.update = true
        elseif arg == "-f" or arg == "--force" then
            opts.force = true
        elseif arg:match("^%-[A-Za-z]+$") then
            for c in arg:sub(2):gmatch(".") do
                if c == "A" then opts.all = true
                elseif c == "n" then opts.dry_run = true
                elseif c == "u" then opts.update = true
                elseif c == "f" then opts.force = true
                end
            end
        elseif arg:sub(1, 1) ~= "-" then
            opts.values[#opts.values + 1] = arg
        end
        i = i + 1
    end
    return opts
end

function Add.run(paths, cwd)
    cwd = Path.resolve_local(cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_args(paths or {})
    local index = Objects.read_index(git_dir)

    local specs = opts.values
    if #specs == 0 then
        if not (opts.all or opts.update) then
            error("Nothing specified, nothing added.", 0)
        end
        specs = { "." }
    end

    local targets = {}
    for _, spec in ipairs(specs) do
        local rel = Path.relpath(repo, Path.resolve_from(cwd, spec))
        rel = rel == "." and "" or rel
        local full = FS.path_join(repo, rel)
        local matched = rel == "" or FS.exists(full)
        if not matched then
            local prefix = rel .. "/"
            for indexed in pairs(index) do
                if indexed == rel or indexed:sub(1, #prefix) == prefix then
                    matched = true
                    break
                end
            end
        end
        if not matched then
            error("fatal: pathspec '" .. spec .. "' did not match any files", 0)
        end
        targets[#targets + 1] = rel
    end

    local staged = opts.dry_run and Objects.read_index(git_dir) or index
    if opts.dry_run then
        staged = {}
        for path, entry in pairs(index) do
            staged[path] = { mode = entry.mode, oid = entry.oid, size = entry.size, stage = entry.stage, path = entry.path }
        end
    end

    local before = {}
    for path, entry in pairs(staged) do
        before[path] = entry.oid
    end

    for _, rel in ipairs(targets) do
        Worktree.add_path(repo, git_dir, staged, rel, nil, {
            force = opts.force,
            update_only = opts.update,
            dry_run = opts.dry_run,
        })
    end

    if opts.dry_run then
        local names = {}
        for path, entry in pairs(staged) do
            if before[path] ~= entry.oid then
                names[#names + 1] = path
            end
        end
        table.sort(names)
        for _, name in ipairs(names) do
            print("add '" .. name .. "'")
        end
        return
    end

    Objects.write_index(git_dir, index, repo)
end

function Add.cli(argv, env)
    return Add.run(argv, env.cwd)
end

return Add
