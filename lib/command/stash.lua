local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")
local Workflow = loadModule("lib.workflow")

local Stash = {}

local function commit_subject(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        return ""
    end
    return Objects.parse_commit(content).message:match("([^\n]+)") or ""
end

function Stash.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local sub = args[1]
    if not sub or sub == "push" or sub == "save" then
        local head = Refs.head_oid(git_dir)
        if not head or head == "" then
            error("cannot stash without commits")
        end
        local snapshot = Workflow.snapshot_worktree_index(repo, git_dir)
        local head_index = Tree.commit_index(git_dir, head)
        if Tree.index_equals(snapshot, head_index) then
            print("No local changes to save")
            return
        end
        local tree = Tree.from_index(git_dir, snapshot, "")
        local branch = Refs.current_branch(git_dir) or "detached"
        local message = "WIP on " .. branch .. ": " .. head:sub(1, 7) .. " " .. commit_subject(git_dir, head)
        local oid = Objects.write_commit(git_dir, tree, { head }, message, {})
        FS.write_file(FS.path_join(git_dir, "refs", "stash"), oid .. "\n")
        Tree.write_index_to_worktree(repo, git_dir, snapshot, head_index, nil, { operation = "stash" })
        print("Saved working directory and index state " .. message)
        return
    end
    if sub == "list" then
        local oid = Refs.read(git_dir, "refs/stash")
        if oid then
            print("stash@{0}: " .. commit_subject(git_dir, oid))
        end
        return
    end
    if sub == "apply" or sub == "pop" then
        local oid = Refs.read(git_dir, "refs/stash")
        if not oid then
            error("No stash entries found.")
        end
        local index = Tree.commit_index(git_dir, oid)
        Tree.write_index_to_worktree(repo, git_dir, Objects.read_index(git_dir), index, nil, { operation = "stash" })
        if sub == "pop" then
            FS.delete(FS.path_join(git_dir, "refs", "stash"))
            print("Dropped refs/stash")
        end
        return
    end
    if sub == "drop" or sub == "clear" then
        FS.delete(FS.path_join(git_dir, "refs", "stash"))
        if sub == "drop" then
            print("Dropped refs/stash")
        end
        return
    end
    error("usage: git stash [push|list|apply|pop|drop|clear]")
end

function Stash.cli(argv, env)
    Stash.run(argv, env.cwd)
end

return Stash
