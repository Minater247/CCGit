local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")

local ShowRef = {}

function ShowRef.run(cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    for _, ref in ipairs(Refs.collect(git_dir)) do
        print(ref.oid .. " " .. ref.name)
    end
end

function ShowRef.cli(_, env)
    return ShowRef.run(env.cwd)
end

return ShowRef
