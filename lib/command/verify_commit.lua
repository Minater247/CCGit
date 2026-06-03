local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local VerifyCommit = {}

function VerifyCommit.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local commits = {}
    for _, arg in ipairs(args or {}) do
        if arg:sub(1, 1) == "-" then
            error("unsupported verify-commit option: " .. arg)
        else
            commits[#commits + 1] = arg
        end
    end
    if #commits == 0 then
        error("usage: git verify-commit <commit>...")
    end
    for _, rev in ipairs(commits) do
        local oid = Revision.resolve(git_dir, rev)
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "commit" then
            error(oid .. " is not a commit")
        end
        local commit = Objects.parse_commit(content)
        if not commit.tree then
            error("missing tree in commit " .. oid)
        end
        Objects.read_loose(git_dir, commit.tree)
    end
end

function VerifyCommit.cli(argv, env)
    return VerifyCommit.run(argv, env.cwd)
end

return VerifyCommit
