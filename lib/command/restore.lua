local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")

local Restore = {}

function Restore.run(args, cwd)
    cwd = Path.resolve_local(cwd or ".")
    local repo, git_dir = Path.require_repo(cwd)
    local staged = false
    local source
    local paths = {}
    local i = 1
    while i <= #(args or {}) do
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
    for _, path in ipairs(paths) do
        local entry = tree_oid and Tree.lookup(git_dir, tree_oid, path) or index[path]
        if not entry then
            error("error: pathspec '" .. path .. "' did not match any file(s) known to git", 0)
        end
        local kind, content = Objects.read_loose(git_dir, entry.oid)
        if kind ~= "blob" then
            error(path .. " is not a file")
        end
        if staged then
            index[path] = { mode = entry.mode, oid = entry.oid }
        else
            FS.write_file(FS.path_join(repo, path), content)
        end
    end
    if staged then
        Objects.write_index(git_dir, index, repo)
    end
end

function Restore.cli(argv, env)
    return Restore.run(argv, env.cwd)
end

return Restore
