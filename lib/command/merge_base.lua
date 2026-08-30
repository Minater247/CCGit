local History = loadModule("lib.history")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local MergeBase = {}

function MergeBase.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local is_ancestor = false
    local values = {}
    for _, arg in ipairs(args) do
        if arg == "--is-ancestor" then
            is_ancestor = true
        elseif arg == "--all" or arg == "-a" then
        elseif arg:sub(1, 1) ~= "-" then
            values[#values + 1] = arg
        end
    end
    if #values < 2 then
        error("usage: git merge-base <commit> <commit>")
    end
    local left = Revision.resolve_commit(git_dir, values[1])
    local right = Revision.resolve_commit(git_dir, values[2])
    if is_ancestor then
        return nil, History.is_ancestor(git_dir, left, right) and 0 or 1
    end
    local found = History.merge_base(git_dir, left, right)
    if found then
        print(found)
    end
    return nil, found and 0 or 1
end

function MergeBase.cli(argv, env)
    local _, code = MergeBase.run(argv, env.cwd)
    return code
end

return MergeBase
