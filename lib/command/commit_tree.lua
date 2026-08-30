local Objects = loadModule("lib.objects")
local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local CommitTree = {}

function CommitTree.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local tree
    local parents = {}
    local message = ""
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "-p" then
            parents[#parents + 1] = Revision.resolve(git_dir, args[i + 1])
            i = i + 1
        elseif arg == "-m" then
            message = args[i + 1] or ""
            i = i + 1
        elseif arg == "-F" then
            message = FS.read_file(Path.resolve_from(cwd, args[i + 1]))
            i = i + 1
        elseif arg:sub(1, 1) ~= "-" and not tree then
            tree = Revision.resolve_tree(git_dir, arg)
        end
        i = i + 1
    end
    if not tree then
        error("commit-tree requires a tree")
    end
    print(Objects.write_commit(git_dir, tree, parents, message, {}))
end

function CommitTree.cli(argv, env)
    CommitTree.run(argv, env.cwd)
end

return CommitTree
