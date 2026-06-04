local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")
local Util = loadModule("lib.util")

local UpdateIndex = {}

local function index_add_file(repo, git_dir, index, rel, opts)
    local full = FS.path_join(repo, rel)
    if not FS.exists(full) then
        if opts.remove or opts.force_remove then
            index[rel] = nil
            return
        end
        if opts.ignore_missing then
            return
        end
        error("unable to stat '" .. rel .. "'")
    end
    if FS.isDir(full) then
        error(rel .. " is a directory")
    end
    local content = FS.read_file(full)
    local oid = opts.info_only and Objects.object_oid("blob", content) or Objects.write_loose(git_dir, "blob", content)
    local entry = index[rel] or {}
    entry.mode = entry.mode or "100644"
    entry.oid = oid
    entry.size = #content
    entry._refresh_stat = true
    if opts.chmod == "+x" then
        entry.mode = "100755"
    elseif opts.chmod == "-x" then
        entry.mode = "100644"
    end
    if opts.assume_unchanged ~= nil then entry.assume_unchanged = opts.assume_unchanged end
    if opts.skip_worktree ~= nil then entry.skip_worktree = opts.skip_worktree end
    if opts.fsmonitor_valid ~= nil then entry.fsmonitor_valid = opts.fsmonitor_valid end
    index[rel] = entry
end

function UpdateIndex.run(args, cwd)
    cwd = Path.resolve_local(cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = {
        add = false,
        remove = false,
        force_remove = false,
        ignore_missing = false,
        info_only = false,
        verbose = false,
        chmod = nil,
        assume_unchanged = nil,
        skip_worktree = nil,
        fsmonitor_valid = nil,
        stdin = false,
        nul = false,
        index_info = false,
        paths = {},
        cacheinfos = {},
        refresh = false,
        index_version = nil,
    }
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "-q" or arg == "--quiet" then
            opts.verbose = false
        elseif arg == "--ignore-submodules" or arg == "--no-ignore-submodules"
            or arg == "--ignore-skip-worktree-entries" or arg == "--no-ignore-skip-worktree-entries"
            or arg == "--clear-resolve-undo"
            or arg == "--split-index" or arg == "--no-split-index"
            or arg == "--untracked-cache" or arg == "--no-untracked-cache"
            or arg == "--test-untracked-cache" or arg == "--force-untracked-cache"
            or arg == "--fsmonitor" or arg == "--no-fsmonitor" then
            error("unsupported update-index option: " .. arg)
        elseif arg == "--refresh" or arg == "--really-refresh" or arg == "--force-write-index" then
            opts.refresh = true
        elseif arg == "--unmerged" then
            error("unsupported update-index option: " .. arg)
        elseif arg == "--add" then
            opts.add = true
        elseif arg == "--no-add" then
            opts.add = false
        elseif arg == "--remove" then
            opts.remove = true
        elseif arg == "--no-remove" then
            opts.remove = false
        elseif arg == "--force-remove" then
            opts.force_remove = true
        elseif arg == "--ignore-missing" then
            opts.ignore_missing = true
        elseif arg == "--no-ignore-missing" then
            opts.ignore_missing = false
        elseif arg == "--info-only" then
            opts.info_only = true
        elseif arg == "--no-info-only" then
            opts.info_only = false
        elseif arg == "--verbose" then
            opts.verbose = true
        elseif arg == "--no-verbose" then
            opts.verbose = false
        elseif arg == "--stdin" then
            opts.stdin = true
        elseif arg == "-z" then
            opts.nul = true
        elseif arg == "--index-info" then
            opts.index_info = true
        elseif arg == "--cacheinfo" then
            local next_arg = args[i + 1]
            local mode, oid, path = tostring(next_arg or ""):match("^(%d+),(%x+),(.+)$")
            if mode then
                opts.cacheinfos[#opts.cacheinfos + 1] = { mode = mode, oid = oid, path = path }
                i = i + 1
            else
                opts.cacheinfos[#opts.cacheinfos + 1] = { mode = args[i + 1], oid = args[i + 2], path = args[i + 3] }
                i = i + 3
            end
        elseif arg == "--chmod" then
            opts.chmod = args[i + 1]
            i = i + 1
        elseif arg:match("^%-%-chmod=") then
            opts.chmod = arg:match("=(.+)$")
        elseif arg == "--assume-unchanged" then
            opts.assume_unchanged = true
        elseif arg == "--no-assume-unchanged" then
            opts.assume_unchanged = false
        elseif arg == "--skip-worktree" then
            opts.skip_worktree = true
        elseif arg == "--no-skip-worktree" then
            opts.skip_worktree = false
        elseif arg == "--fsmonitor-valid" then
            opts.fsmonitor_valid = true
        elseif arg == "--no-fsmonitor-valid" then
            opts.fsmonitor_valid = false
        elseif arg == "--index-version" then
            opts.index_version = tonumber(args[i + 1])
            if opts.index_version ~= 2 and opts.index_version ~= 3 then
                error("unsupported git index version " .. tostring(args[i + 1]))
            end
            i = i + 1
        elseif arg:match("^%-%-index%-version=") then
            opts.index_version = tonumber(arg:match("=(.+)$"))
            if opts.index_version ~= 2 and opts.index_version ~= 3 then
                error("unsupported git index version " .. tostring(arg:match("=(.+)$")))
            end
        elseif arg == "--no-index-version" then
            opts.index_version = nil
        elseif arg == "--show-index-version" then
            print(tostring(Objects.read_index_version(git_dir)))
        elseif arg == "-g" or arg == "--again" then
            local head = Refs.head_oid(git_dir)
            if head and head ~= "" then
                local head_index = Tree.commit_index(git_dir, head)
                for path, entry in pairs(Objects.read_index(git_dir)) do
                    if not head_index[path] or head_index[path].oid ~= entry.oid then
                        opts.paths[#opts.paths + 1] = path
                    end
                end
            end
        elseif arg == "--replace" or arg == "--no-replace" or arg == "--unresolve" then
            error("unsupported update-index option: " .. arg)
        elseif arg == "--" then
            for j = i + 1, #args do opts.paths[#opts.paths + 1] = args[j] end
            break
        elseif arg:sub(1, 1) ~= "-" then
            opts.paths[#opts.paths + 1] = arg
        end
        i = i + 1
    end

    local index = Objects.read_index(git_dir)
    for _, item in ipairs(opts.cacheinfos) do
        index[Util.normalize_path(item.path)] = { mode = item.mode, oid = item.oid, size = 0 }
    end
    if opts.index_info then
        local data = io.read("*a") or ""
        for _, line in ipairs(Util.split_lines(data)) do
            if line ~= "" then
                local mode, oid, stage, path = line:match("^(%d+) (%x+) (%d+)\t(.+)$")
                if mode and stage == "0" then
                    index[Util.normalize_path(path)] = { mode = mode, oid = oid, size = 0 }
                elseif mode and oid == string.rep("0", 40) then
                    index[Util.normalize_path(stage or "")] = nil
                end
            end
        end
    end
    if opts.stdin then
        local data = io.read("*a") or ""
        local pattern = opts.nul and "([^%z]+)" or "([^\n]+)"
        for path in data:gmatch(pattern) do
            opts.paths[#opts.paths + 1] = path:gsub("\r$", "")
        end
    end
    for _, path in ipairs(opts.paths) do
        local rel = Path.relpath(repo, Path.resolve_from(cwd, path))
        if opts.force_remove then
            index[rel] = nil
        else
            index_add_file(repo, git_dir, index, rel, opts)
        end
        if opts.verbose then
            print(rel)
        end
    end
    Objects.write_index(git_dir, index, repo, opts.index_version)
end

function UpdateIndex.cli(argv, env)
    UpdateIndex.run(argv, env.cwd)
end

return UpdateIndex
