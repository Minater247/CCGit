local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Workflow = loadModule("lib.workflow")

local CherryPick = {}

function CherryPick.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd or ".")
    local no_commit = false
    local revs = {}
    for _, arg in ipairs(args or {}) do
        if arg == "-n" or arg == "--no-commit" then
            no_commit = true
        elseif arg:sub(1, 1) ~= "-" then
            revs[#revs + 1] = Revision.resolve(git_dir, arg)
        end
    end
    if #revs == 0 then
        error("usage: git cherry-pick <commit>...")
    end
    for _, oid in ipairs(revs) do
        Workflow.apply_commit_delta(repo, git_dir, oid, false, no_commit)
    end
end

function CherryPick.cli(argv, env)
    CherryPick.run(argv, env.cwd)
end

return CherryPick
