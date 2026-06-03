local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Tree = loadModule("lib.tree")

local WriteTree = {}

function WriteTree.run(cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    print(Tree.from_index(git_dir, Objects.read_index(git_dir), ""))
end

function WriteTree.cli(_, env)
    WriteTree.run(env.cwd)
end

return WriteTree
