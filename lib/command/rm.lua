local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")
local WorktreeState = loadModule("lib.worktree_state")

local Rm = {}

function Rm.run(args, cwd)
    cwd = Path.resolve_local(cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local cached = false
    local force = false
    local dry_run = false
    local recursive = false
    local ignore_unmatch = false
    local paths = {}
    for _, arg in ipairs(args) do
        if arg == "--cached" then
            cached = true
        elseif arg == "-f" or arg == "--force" then
            force = true
        elseif arg == "-n" or arg == "--dry-run" then
            dry_run = true
        elseif arg == "-r" or arg == "--recursive" then
            recursive = true
        elseif arg == "--ignore-unmatch" then
            ignore_unmatch = true
        elseif arg:match("^%-[A-Za-z]+$") then
            if arg:find("f", 1, true) then force = true end
            if arg:find("n", 1, true) then dry_run = true end
            if arg:find("r", 1, true) then recursive = true end
        elseif arg:sub(1, 1) ~= "-" then
            paths[#paths + 1] = Path.relpath(repo, Path.resolve_from(cwd, arg))
        end
    end
    if #paths == 0 then
        error("usage: git rm [--cached] <file>...")
    end
    local index = Objects.read_index(git_dir)
    local head = Refs.head_oid(git_dir)
    local head_tree = head and head ~= "" and Tree.commit_index(git_dir, head) or {}
    local index_modified = WorktreeState.index_modified(git_dir)
    local targets = {}
    local dirs_to_delete = {}
    for _, path in ipairs(paths) do
        local entry = index[path]
        local expanded = {}
        if entry then
            expanded[#expanded + 1] = path
        else
            local prefix = path .. "/"
            for indexed in pairs(index) do
                if indexed:sub(1, #prefix) == prefix then
                    expanded[#expanded + 1] = indexed
                end
            end
            table.sort(expanded)
            if #expanded > 0 and not recursive then
                error("fatal: not removing '" .. path .. "' recursively without -r", 0)
            end
            if #expanded > 0 then
                dirs_to_delete[path] = true
            end
        end
        if #expanded == 0 and not ignore_unmatch then
            error("fatal: pathspec '" .. path .. "' did not match any files", 0)
        end
        for _, target in ipairs(expanded) do
            entry = index[target]
            if not force and not cached then
                if not head_tree[target] or head_tree[target].oid ~= entry.oid or head_tree[target].mode ~= entry.mode then
                    error("error: the following file has changes staged in the index:\n    " .. target .. "\n(use --cached to keep the file, or -f to force removal)", 0)
                end
                local changed = WorktreeState.changed(repo, target, entry, index_modified)
                if changed then
                    error("error: the following file has local modifications:\n    " .. target .. "\n(use --cached to keep the file, or -f to force removal)", 0)
                end
            end
            if not targets[target] then
                targets[target] = true
            end
        end
    end
    local ordered = {}
    for path in pairs(targets) do ordered[#ordered + 1] = path end
    table.sort(ordered)
    for _, path in ipairs(ordered) do
        print("rm '" .. path .. "'")
    end
    if dry_run then
        return
    end
    for _, path in ipairs(ordered) do
        index[path] = nil
        if not cached and FS.exists(FS.path_join(repo, path)) then
            FS.delete(FS.path_join(repo, path))
            FS.prune_empty_dirs(repo, path)
        end
    end
    if not cached then
        local dirs = {}
        for path in pairs(dirs_to_delete) do dirs[#dirs + 1] = path end
        table.sort(dirs, function(a, b) return #a > #b end)
        for _, path in ipairs(dirs) do
            local full = FS.path_join(repo, path)
            if FS.exists(full) and FS.isDir(full) and #FS.list(full) == 0 then
                FS.delete(full)
                FS.prune_empty_dirs(repo, path)
            end
        end
    end
    Objects.write_index(git_dir, index, repo)
end

function Rm.cli(argv, env)
    return Rm.run(argv, env.cwd)
end

return Rm
