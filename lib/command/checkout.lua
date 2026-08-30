local Args = loadModule("lib.args")
local ConfigStore = loadModule("lib.config_store")
local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Restore = loadModule("lib.command.restore")
local Revision = loadModule("lib.revision")

local Checkout = {}

local function unique_remote_tracking_branch(git_dir, branch)
    if not branch or branch == "" or branch:find("/", 1, true) then
        return nil
    end
    local matches = {}
    for _, ref in ipairs(Refs.collect(git_dir)) do
        local remote, name = ref.name:match("^refs/remotes/([^/]+)/(.+)$")
        if remote and name == branch and name ~= "HEAD" and ConfigStore.remote_url(git_dir, remote) then
            matches[#matches + 1] = { remote = remote, name = name, ref = ref.name, oid = ref.oid }
        end
    end
    if #matches == 1 then
        return matches[1]
    end
end

local function moving_message(from, target)
    return "checkout: moving from " .. from .. " to " .. target
end

local function subject_of(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        return ""
    end
    return Objects.parse_commit(content).message:match("([^\n]*)") or ""
end

local function move_worktree(repo, oid, force)
    if not force then
        Objects.assert_checkout_safe(repo, oid)
    end
    Objects.checkout_commit(repo, oid, nil, { prechecked = true, force = force })
end

local function report_local_changes(repo, git_dir, opts)
    if opts.quiet then
        return
    end
    local WorktreeState = loadModule("lib.worktree_state")
    local index = Objects.read_index(git_dir)
    local index_modified = WorktreeState.index_modified(git_dir)
    local rows = {}
    for path, entry in pairs(index) do
        local full = FS.path_join(repo, path)
        if not FS.exists(full) or FS.isDir(full) then
            rows[#rows + 1] = "D\t" .. path
        elseif WorktreeState.changed(repo, path, entry, index_modified) then
            rows[#rows + 1] = "M\t" .. path
        end
    end
    table.sort(rows)
    for _, row in ipairs(rows) do
        print(row)
    end
end

local function report_previous_head(git_dir, was_detached, old, target, opts)
    if opts.quiet or not was_detached or not old or old == Refs.zero_oid() or old == target then
        return
    end
    print("Previous HEAD position was " .. old:sub(1, 7) .. " " .. subject_of(git_dir, old))
end

local function set_head_ref(git_dir, branch)
    FS.write_file(FS.path_join(git_dir, "HEAD"), "ref: refs/heads/" .. branch .. "\n")
end

local function say(opts, text)
    if not opts.quiet then
        print(text)
    end
end

local function track_upstream(git_dir, branch, remote, remote_branch)
    ConfigStore.branch_set(git_dir, branch, "remote", remote)
    ConfigStore.branch_set(git_dir, branch, "merge", "refs/heads/" .. remote_branch)
end

function Checkout.run(target, opts)
    local repo, git_dir = Path.require_repo(opts.cwd)
    if target == "-" then
        target = Revision.nth_prior_checkout(git_dir, 1)
        if not target then
            error("fatal: could not resolve '-'", 0)
        end
    end
    local from = Refs.current_branch(git_dir) or Refs.head_oid(git_dir) or "HEAD"
    local old = Refs.head_oid(git_dir) or Refs.zero_oid()
    local was_detached = Refs.current_branch(git_dir) == nil

    if opts.orphan then
        Refs.assert_name("refs/heads/" .. opts.orphan)
        if Refs.read(git_dir, "refs/heads/" .. opts.orphan) then
            error("fatal: a branch named '" .. opts.orphan .. "' already exists", 0)
        end
        if opts.empty_orphan then
            local index = Objects.read_index(git_dir)
            for path in pairs(index) do
                local full = FS.path_join(repo, path)
                if FS.exists(full) and not FS.isDir(full) then
                    FS.delete(full)
                    FS.prune_empty_dirs(repo, path)
                end
            end
            Objects.write_index(git_dir, {}, repo)
        end
        set_head_ref(git_dir, opts.orphan)
        say(opts, "Switched to a new branch '" .. opts.orphan .. "'")
        return
    end

    if opts.new_branch then
        local branch = opts.new_branch
        Refs.assert_name("refs/heads/" .. branch)
        local existing = Refs.read(git_dir, "refs/heads/" .. branch)
        if existing and not opts.force_create then
            error("fatal: a branch named '" .. branch .. "' already exists", 0)
        end
        local start = Revision.resolve_commit(git_dir, target or "HEAD")
        move_worktree(repo, start, opts.force)
        Refs.write(git_dir, "refs/heads/" .. branch, start, "branch: Created from " .. (target or "HEAD"))
        local remote_branch = target and unique_remote_tracking_branch(git_dir, target)
        if opts.track and target then
            local remote, name = target:match("^([^/]+)/(.+)$")
            if remote_branch then
                track_upstream(git_dir, branch, remote_branch.remote, remote_branch.name)
            elseif remote and Refs.read(git_dir, "refs/remotes/" .. target) then
                track_upstream(git_dir, branch, remote, name)
            end
        end
        set_head_ref(git_dir, branch)
        Refs.append_reflog(git_dir, "HEAD", old, start, moving_message(from, branch))
        if existing and from == branch then
            say(opts, "Reset branch '" .. branch .. "'")
        elseif existing then
            say(opts, "Switched to and reset branch '" .. branch .. "'")
        else
            say(opts, "Switched to a new branch '" .. branch .. "'")
        end
        return
    end

    if opts.detach then
        local oid = Revision.resolve_commit(git_dir, target or "HEAD")
        move_worktree(repo, oid, opts.force)
        FS.write_file(FS.path_join(git_dir, "HEAD"), oid .. "\n")
        Refs.append_reflog(git_dir, "HEAD", old, oid, moving_message(from, target or "HEAD"))
        say(opts, "HEAD is now at " .. oid:sub(1, 7) .. " " .. subject_of(git_dir, oid))
        return
    end

    local branch_oid = target and Refs.read(git_dir, "refs/heads/" .. target)
    if branch_oid then
        if Refs.current_branch(git_dir) == target then
            if opts.force then
                move_worktree(repo, branch_oid, true)
            end
            say(opts, "Already on '" .. target .. "'")
            return
        end
        move_worktree(repo, branch_oid, opts.force)
        set_head_ref(git_dir, target)
        Refs.append_reflog(git_dir, "HEAD", old, branch_oid, moving_message(from, target))
        report_previous_head(git_dir, was_detached, old, branch_oid, opts)
        say(opts, "Switched to branch '" .. target .. "'")
        report_local_changes(repo, git_dir, opts)
        return
    end

    local remote_branch = not opts.no_guess and unique_remote_tracking_branch(git_dir, target) or nil
    if remote_branch then
        move_worktree(repo, remote_branch.oid, opts.force)
        Refs.write(git_dir, "refs/heads/" .. target, remote_branch.oid,
            "branch: Created from " .. remote_branch.remote .. "/" .. remote_branch.name)
        track_upstream(git_dir, target, remote_branch.remote, remote_branch.name)
        set_head_ref(git_dir, target)
        Refs.append_reflog(git_dir, "HEAD", old, remote_branch.oid, moving_message(from, target))
        say(opts, "Switched to a new branch '" .. target .. "'")
        say(opts, "branch '" .. target .. "' set up to track '" .. remote_branch.remote .. "/" .. remote_branch.name .. "'.")
        return
    end

    local ok, oid = pcall(Revision.resolve_commit, git_dir, target or "HEAD")
    if not ok then
        if target then
            error("error: pathspec '" .. target .. "' did not match any file(s) known to git", 0)
        end
        error(oid, 0)
    end
    move_worktree(repo, oid, opts.force)
    FS.write_file(FS.path_join(git_dir, "HEAD"), oid .. "\n")
    Refs.append_reflog(git_dir, "HEAD", old, oid, moving_message(from, target or "HEAD"))
    say(opts, "HEAD is now at " .. oid:sub(1, 7) .. " " .. subject_of(git_dir, oid))
end

function Checkout.restore_paths(paths, source, cwd)
    local args = {}
    if source then
        args[#args + 1] = "--source=" .. source
    end
    for _, path in ipairs(paths) do
        args[#args + 1] = path
    end
    return Restore.run(args, cwd)
end

local function names_index_path(cwd, value)
    local ok, repo, git_dir = pcall(Path.require_repo, cwd)
    if not ok then
        return false
    end
    local resolved_ok, rel = pcall(function()
        return Path.relpath(repo, Path.resolve_from(cwd, value))
    end)
    if not resolved_ok then
        return false
    end
    return Objects.read_index(git_dir)[rel] ~= nil
end

function Checkout.options(parsed, env, empty_orphan)
    return {
        cwd = env.cwd,
        new_branch = parsed.options.b or parsed.options.c or parsed.options.B or parsed.options.C
            or parsed.options.create or parsed.options["force-create"],
        force_create = parsed.options.B ~= nil or parsed.options.C ~= nil or parsed.options["force-create"] ~= nil,
        orphan = parsed.options.orphan,
        empty_orphan = empty_orphan,
        detach = parsed.flags.detach or parsed.flags.d,
        force = parsed.flags.f or parsed.flags.force or parsed.flags["discard-changes"],
        track = parsed.options.t or parsed.options.track or parsed.flags.t or parsed.flags.track,
        no_guess = parsed.flags.guess == false,
        quiet = parsed.flags.q or parsed.flags.quiet,
    }
end

function Checkout.cli(argv, env)
    local parsed = Args.parse(argv, {
        options = {
            b = "value",
            B = "value",
            orphan = "value",
            t = "optional",
            track = "optional",
        },
    })
    local opts = Checkout.options(parsed, env, false)
    if opts.new_branch or opts.orphan then
        return Checkout.run(parsed.values[1], opts)
    end
    if #parsed.passthrough > 0 then
        return Checkout.restore_paths(parsed.passthrough, parsed.values[1], env.cwd)
    end
    local target = parsed.values[1]
    if target and #parsed.values == 1 and not opts.detach then
        local _, git_dir = Path.require_repo(env.cwd)
        local resolvable = pcall(Revision.resolve, git_dir, target)
            or Refs.read(git_dir, "refs/heads/" .. target) ~= nil
        if not resolvable and names_index_path(env.cwd, target) then
            return Checkout.restore_paths({ target }, nil, env.cwd)
        end
    end
    return Checkout.run(target, opts)
end

return Checkout
