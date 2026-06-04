local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local Reset = {}

function Reset.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local hard = false
    local rev = "HEAD"
    for _, arg in ipairs(args) do
        if arg == "--hard" then hard = true else rev = arg end
    end
    local oid = Revision.resolve(git_dir, rev)
    Refs.update_head(git_dir, oid, "reset: moving to " .. rev)
    if hard then
        Objects.checkout_commit(repo, oid, nil, { force = true })
    end
    print("HEAD is now at " .. oid:sub(1, 7))
end

function Reset.cli(argv, env)
    return Reset.run(argv, env.cwd)
end

return Reset
