local Args = loadModule("lib.args")
local ConfigStore = loadModule("lib.config_store")
local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local Checkout = {}

local function unique_remote_tracking_branch(git_dir, branch)
    if not branch or branch == "" or branch:find("/", 1, true) then
        return nil
    end
    local matches = {}
    for _, ref in ipairs(Refs.collect(git_dir)) do
        local remote, name = ref.name:match("^refs/remotes/([^/]+)/(.+)$")
        if remote and name == branch and name ~= "HEAD" then
            matches[#matches + 1] = { remote = remote, name = name, ref = ref.name, oid = ref.oid }
        end
    end
    if #matches == 1 then
        return matches[1]
    end
end

function Checkout.run(target, opts)
    local repo, git_dir = Path.require_repo(opts.cwd)
    if opts.new_branch then
        local start = Revision.resolve(git_dir, target or "HEAD")
        local old = Refs.head_oid(git_dir) or Refs.zero_oid()
        Objects.assert_checkout_safe(repo, start)
        Refs.write(git_dir, "refs/heads/" .. opts.new_branch, start, "branch: Created from " .. (target or "HEAD"))
        FS.write_file(FS.path_join(git_dir, "HEAD"), "ref: refs/heads/" .. opts.new_branch .. "\n")
        Refs.append_reflog(git_dir, "HEAD", old, start, "checkout: moving to " .. opts.new_branch)
        Objects.checkout_commit(repo, start, nil, { prechecked = true })
        print("Switched to a new branch '" .. opts.new_branch .. "'")
        return
    end
    local branch_oid = target and Refs.read(git_dir, "refs/heads/" .. target)
    if branch_oid then
        local old = Refs.head_oid(git_dir) or Refs.zero_oid()
        Objects.assert_checkout_safe(repo, branch_oid)
        FS.write_file(FS.path_join(git_dir, "HEAD"), "ref: refs/heads/" .. target .. "\n")
        Refs.append_reflog(git_dir, "HEAD", old, branch_oid, "checkout: moving to " .. target)
        Objects.checkout_commit(repo, branch_oid, nil, { prechecked = true })
        print("Switched to branch '" .. target .. "'")
        return
    end
    local remote_branch = unique_remote_tracking_branch(git_dir, target)
    if remote_branch then
        local old = Refs.head_oid(git_dir) or Refs.zero_oid()
        Objects.assert_checkout_safe(repo, remote_branch.oid)
        Refs.write(git_dir, "refs/heads/" .. target, remote_branch.oid, "branch: Created from " .. remote_branch.remote .. "/" .. remote_branch.name)
        ConfigStore.branch_set(git_dir, target, "remote", remote_branch.remote)
        ConfigStore.branch_set(git_dir, target, "merge", "refs/heads/" .. remote_branch.name)
        FS.write_file(FS.path_join(git_dir, "HEAD"), "ref: refs/heads/" .. target .. "\n")
        Refs.append_reflog(git_dir, "HEAD", old, remote_branch.oid, "checkout: moving to " .. target)
        Objects.checkout_commit(repo, remote_branch.oid, nil, { prechecked = true })
        print("Switched to a new branch '" .. target .. "'")
        print("branch '" .. target .. "' set up to track '" .. remote_branch.remote .. "/" .. remote_branch.name .. "'.")
        return
    end
    local ok, oid = pcall(Revision.resolve, git_dir, target or "HEAD")
    if not ok then
        if target then
            error("error: pathspec '" .. target .. "' did not match any file(s) known to git", 0)
        end
        error(oid, 0)
    end
    local old = Refs.head_oid(git_dir) or Refs.zero_oid()
    Objects.assert_checkout_safe(repo, oid)
    FS.write_file(FS.path_join(git_dir, "HEAD"), oid .. "\n")
    Refs.append_reflog(git_dir, "HEAD", old, oid, "checkout: moving to " .. (target or "HEAD"))
    Objects.checkout_commit(repo, oid, nil, { prechecked = true })
    print("HEAD is now at " .. oid:sub(1, 7))
end

function Checkout.cli(argv, env)
    local parsed = Args.parse(argv, {
        options = {
            b = "value",
        },
    })
    if parsed.options.b then
        Checkout.run(parsed.values[1] or "HEAD", {
            cwd = env.cwd,
            new_branch = parsed.options.b,
        })
        return
    end
    Checkout.run(parsed.values[1], { cwd = env.cwd })
end

return Checkout
