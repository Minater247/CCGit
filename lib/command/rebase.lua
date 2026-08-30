local History = loadModule("lib.history")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Workflow = loadModule("lib.workflow")

local Rebase = {}

function Rebase.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    if args[1] == "--abort" then
        error("no rebase in progress")
    end
    local upstream
    for _, arg in ipairs(args) do
        if arg:sub(1, 1) ~= "-" then
            upstream = arg
            break
        end
    end
    if not upstream then
        error("usage: git rebase <upstream>")
    end
    local head = Refs.head_oid(git_dir)
    local onto = Revision.resolve_commit(git_dir, upstream)
    if head == onto then
        print("Current branch is up to date.")
        return
    end
    local base = History.merge_base(git_dir, head, onto)
    if not base then
        error("refusing to rebase unrelated histories")
    end
    if base == head then
        Objects.assert_checkout_safe(repo, onto)
        Objects.checkout_commit(repo, onto, nil, { prechecked = true })
        Refs.update_head(git_dir, onto, "rebase: fast-forward")
        print("Fast-forwarded " .. (Refs.current_branch(git_dir) or "HEAD") .. " to " .. upstream)
        return
    end
    local commits = {}
    local oid = head
    while oid and oid ~= "" and oid ~= base do
        commits[#commits + 1] = oid
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "commit" then
            break
        end
        oid = Objects.parse_commit(content).parents[1]
    end
    Objects.assert_checkout_safe(repo, onto)
    Objects.checkout_commit(repo, onto, nil, { prechecked = true })
    Refs.update_head(git_dir, onto, "rebase: checkout " .. upstream)
    for i = #commits, 1, -1 do
        Workflow.apply_commit_delta(repo, git_dir, commits[i], false, false)
    end
    print("Successfully rebased and updated " .. (Refs.current_branch(git_dir) or "HEAD") .. ".")
end

function Rebase.cli(argv, env)
    Rebase.run(argv, env.cwd)
end

return Rebase
