local Args = loadModule("lib.args")
local ConfigStore = loadModule("lib.config_store")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")
local Worktree = loadModule("lib.worktree")

local Commit = {}

local function no_changes(git_dir, head, index)
    if not head or head == "" then
        return next(index) == nil
    end
    return Tree.index_equals(index, Tree.commit_index(git_dir, head))
end

local function print_nothing_to_commit(git_dir, head)
    print("On branch " .. (Refs.current_branch(git_dir) or "HEAD"))
    if not head or head == "" then
        print("")
        print("Initial commit")
        print("")
        print("nothing to commit (create/copy files and use \"git add\" to track)")
    else
        print("nothing to commit, working tree clean")
    end
end

function Commit.run(message, opts)
    opts = opts or {}
    local repo, git_dir = Path.require_repo(opts.cwd or ".")
    if opts.all then
        local index = Objects.read_index(git_dir)
        Worktree.add_path(repo, git_dir, index, ".")
        Objects.write_index(git_dir, index, repo)
    end
    local index = Objects.read_index(git_dir)
    local parent = Refs.head_oid(git_dir)
    local parents = {}
    if parent and parent ~= "" then
        parents[#parents + 1] = parent
    end
    if not opts.allow_empty and no_changes(git_dir, parent, index) then
        print_nothing_to_commit(git_dir, parent)
        return nil, 1
    end
    ConfigStore.require_identity(git_dir)
    local tree = Tree.from_index(git_dir, index, "")
    local oid = Objects.write_commit(git_dir, tree, parents, message, opts)
    Refs.update_head(git_dir, oid, "commit: " .. message:gsub("\n.*$", ""))
    Objects.checkout_commit(repo, oid)
    print("[" .. (Refs.current_branch(git_dir) or "detached HEAD") .. " " .. oid:sub(1, 7) .. "] " .. message:gsub("\n.*$", ""))
    return oid
end

function Commit.cli(argv, env)
    local parsed = Args.parse(argv, {
        options = {
            m = "value",
            message = "value",
        },
    })
    local message = parsed.options.m or parsed.options.message
    if not message then
        error("commit requires -m <message>")
    end
    local _, code = Commit.run(message, {
        cwd = env.cwd,
        all = parsed.flags.a or parsed.flags.all,
        allow_empty = parsed.flags["allow-empty"],
    })
    return code
end

return Commit
