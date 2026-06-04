local FS = loadModule("lib.fs")
local History = loadModule("lib.history")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")
local Workflow = loadModule("lib.workflow")

local Merge = {}

function Merge.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local no_commit = false
    local target
    for _, arg in ipairs(args) do
        if arg == "--no-commit" then
            no_commit = true
        elseif arg:sub(1, 1) ~= "-" then
            target = arg
        end
    end
    if not target then
        error("usage: git merge <commit>")
    end
    local head = Refs.head_oid(git_dir)
    local ok, theirs = pcall(Revision.resolve, git_dir, target)
    if not ok then
        error("merge: " .. target .. " - not something we can merge", 0)
    end
    if head == theirs then
        print("Already up to date.")
        return
    end
    if History.is_ancestor(git_dir, head, theirs) then
        Objects.assert_checkout_safe(repo, theirs)
        Refs.update_head(git_dir, theirs, "merge " .. target .. ": Fast-forward")
        Objects.checkout_commit(repo, theirs, nil, { prechecked = true })
        print("Fast-forward")
        return
    end
    if History.is_ancestor(git_dir, theirs, head) then
        print("Already up to date.")
        return
    end
    local base = History.merge_base(git_dir, head, theirs)
    if not base then
        error("refusing to merge unrelated histories")
    end
    local merged, conflicts = Workflow.apply_three_way(git_dir, Tree.commit_index(git_dir, base), Tree.commit_index(git_dir, head), Tree.commit_index(git_dir, theirs))
    Tree.write_index_to_worktree(repo, git_dir, Objects.read_index(git_dir), merged, nil, { operation = "merge" })
    if #conflicts > 0 then
        FS.write_file(FS.path_join(git_dir, "MERGE_HEAD"), theirs .. "\n")
        print("Automatic merge failed; fix conflicts and then commit the result.")
        return
    end
    if no_commit then
        FS.write_file(FS.path_join(git_dir, "MERGE_HEAD"), theirs .. "\n")
        print("Automatic merge went well; stopped before committing as requested")
        return
    end
    local tree = Tree.from_index(git_dir, merged, "")
    local message = "Merge " .. target
    local oid = Objects.write_commit(git_dir, tree, { head, theirs }, message, {})
    Refs.update_head(git_dir, oid, "merge " .. target)
    Objects.checkout_commit(repo, oid, nil, { prechecked = true })
    print("Merge made by the 'ort' strategy.")
end

function Merge.cli(argv, env)
    Merge.run(argv, env.cwd)
end

return Merge
