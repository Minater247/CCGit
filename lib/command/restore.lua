local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")

local Restore = {}

function Restore.run(args, cwd)
    cwd = Path.resolve_local(cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local staged = false
    local source
    local paths = {}
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "--staged" then
            staged = true
        elseif arg == "--source" then
            source = args[i + 1]
            i = i + 1
        elseif arg:match("^%-%-source=") then
            source = arg:match("=(.+)$")
        elseif arg:sub(1, 1) ~= "-" then
            paths[#paths + 1] = Path.relpath(repo, Path.resolve_from(cwd, arg))
        end
        i = i + 1
    end
    if #paths == 0 then
        error("usage: git restore [--source=<tree>] [--staged] <path>...")
    end
    local index = Objects.read_index(git_dir)
    local tree_oid = source and Revision.resolve_tree(git_dir, source)
    if staged and not source then
        local head = Refs.head_oid(git_dir)
        tree_oid = head and head ~= "" and Revision.resolve_tree(git_dir, head) or nil
    end
    local index_updates = {}
    local writes = {}
    for _, path in ipairs(paths) do
        local entry
        if staged then
            entry = tree_oid and Tree.lookup(git_dir, tree_oid, path) or nil
        else
            entry = tree_oid and Tree.lookup(git_dir, tree_oid, path) or index[path]
        end
        if staged and not source and not entry then
            if not index[path] then
                error("error: pathspec '" .. path .. "' did not match any file(s) known to git", 0)
            end
            index_updates[#index_updates + 1] = { path = path, entry = nil }
            goto continue
        end
        if not entry then
            error("error: pathspec '" .. path .. "' did not match any file(s) known to git", 0)
        end
        if staged then
            index_updates[#index_updates + 1] = { path = path, entry = { mode = entry.mode, oid = entry.oid } }
        else
            local kind, content = Objects.read_loose(git_dir, entry.oid)
            if kind ~= "blob" then
                error(path .. " is not a file")
            end
            writes[#writes + 1] = { path = path, content = content, oid = entry.oid }
        end
        ::continue::
    end
    local refreshed = false
    for _, item in ipairs(writes) do
        FS.write_file(FS.path_join(repo, item.path), item.content)
        local entry = index[item.path]
        if entry and entry.oid == item.oid then
            entry.size = #item.content
            entry._refresh_stat = true
            refreshed = true
        end
    end
    if staged then
        for _, item in ipairs(index_updates) do
            index[item.path] = item.entry
        end
        Objects.write_index(git_dir, index, repo)
    elseif refreshed then
        Objects.write_index(git_dir, index, repo)
    end
end

function Restore.cli(argv, env)
    return Restore.run(argv, env.cwd)
end

return Restore
