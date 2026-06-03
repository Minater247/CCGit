local History = loadModule("lib.history")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local MergeBase = {}

function MergeBase.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    if #args < 2 then
        error("usage: git merge-base <commit> <commit>")
    end
    local left = Revision.resolve(git_dir, args[1])
    local right = Revision.resolve(git_dir, args[2])
    local found = History.merge_base(git_dir, left, right)
    if found then
        print(found)
    end
end

function MergeBase.cli(argv, env)
    return MergeBase.run(argv, env.cwd)
end

return MergeBase
