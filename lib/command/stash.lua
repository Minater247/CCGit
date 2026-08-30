local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")
local Workflow = loadModule("lib.workflow")

local Util = loadModule("lib.util")

local Stash = {}

local function stash_ref_path(git_dir)
    return FS.path_join(git_dir, "refs", "stash")
end

local function stash_log_path(git_dir)
    return FS.path_join(git_dir, "logs", "refs", "stash")
end

local function read_stack(git_dir)
    local out = {}
    local path = stash_log_path(git_dir)
    if not FS.exists(path) then
        local oid = Refs.read(git_dir, "refs/stash")
        if oid then
            out[1] ={ line = nil, oid = oid, message = "" }
        end
        return out
    end
    for _, line in ipairs(Util.split_lines(FS.read_file(path))) do
        if line ~= "" then
            local _, new = line:match("^(%x+) (%x+) ")
            if new then
                out[#out + 1] = { line = line, oid = new, message = line:match("\t(.*)$") or "" }
            end
        end
    end
    return out
end

local function write_stack(git_dir, entries)
    if #entries == 0 then
        FS.delete(stash_log_path(git_dir))
        FS.delete(stash_ref_path(git_dir))
        return
    end
    local lines = {}
    for _, entry in ipairs(entries) do
        if entry.line then
            lines[#lines + 1] = entry.line
        end
    end
    if #lines > 0 then
        FS.write_file(stash_log_path(git_dir), table.concat(lines, "\n") .. "\n")
    end
    FS.write_file(stash_ref_path(git_dir), entries[#entries].oid .. "\n")
end

local function stack_position(stack, selector)
    if not selector or selector == "" then
        return #stack
    end
    local n = selector:match("^stash@{(%d+)}$") or selector:match("^(%d+)$")
    if not n then
        error("fatal: '" .. selector .. "' is not a stash reference", 0)
    end
    local position = #stack - tonumber(n)
    if position < 1 then
        error("fatal: log for 'stash' only has " .. tostring(#stack) .. " entries", 0)
    end
    return position
end

local function parse_args(args)
    local opts = { sub = nil, include_untracked = false, selector = nil }
    for _, arg in ipairs(args or {}) do
        if arg == "-u" or arg == "--include-untracked" then
            opts.include_untracked = true
        elseif not opts.sub then
            opts.sub = arg
        elseif not opts.selector then
            opts.selector = arg
        end
    end
    return opts
end

local function commit_subject(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        return ""
    end
    return Objects.parse_commit(content).message:match("([^\n]+)") or ""
end

local function write_tree_commit(git_dir, index, parents, message)
    local tree = Tree.from_index(git_dir, index, "")
    return Objects.write_commit(git_dir, tree, parents or {}, message, {})
end

local function write_untracked(repo, git_dir, index)
    local writes = {}
    for path, entry in pairs(index) do
        local full = FS.path_join(repo, path)
        if FS.exists(full) then
            error("error: untracked working tree file '" .. path .. "' would be overwritten by stash", 0)
        end
        local kind, content = Objects.read_loose(git_dir, entry.oid)
        if kind ~= "blob" then
            error(entry.oid .. " is not a blob")
        end
        writes[#writes + 1] = { path = path, content = content }
    end
    for _, item in ipairs(writes) do
        FS.write_file(FS.path_join(repo, item.path), item.content)
    end
end

local function index_entry_equal(a, b)
    if not a and not b then
        return true
    end
    return a and b and a.oid == b.oid and a.mode == b.mode
end

local function reset_stashed_paths(repo, git_dir, paths, head_index)
    local writes = {}
    local deletes = {}
    for path in pairs(paths) do
        local target = head_index[path]
        local full = FS.path_join(repo, path)
        if target then
            local kind, content = Objects.read_loose(git_dir, target.oid)
            if kind ~= "blob" then
                error(target.oid .. " is not a blob")
            end
            writes[#writes + 1] = { path = path, content = content }
        elseif FS.exists(full) then
            deletes[#deletes + 1] = path
        end
    end
    for _, path in ipairs(deletes) do
        FS.delete(FS.path_join(repo, path))
    end
    for _, item in ipairs(writes) do
        FS.write_file(FS.path_join(repo, item.path), item.content)
    end
    for _, entry in pairs(head_index) do
        entry._refresh_stat = true
    end
    Objects.write_index(git_dir, head_index, repo)
end

local function apply_stash(repo, git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        error(oid .. " is not a commit")
    end
    local commit = Objects.parse_commit(content)
    local base_oid = commit.parents[1]
    if not base_oid then
        error("stash has no base commit")
    end
    local base = Tree.commit_index(git_dir, base_oid)
    local current = Objects.read_index(git_dir)
    local theirs = Tree.commit_index(git_dir, oid)
    local result, conflicts = Workflow.apply_three_way(git_dir, base, current, theirs)
    Tree.write_index_to_worktree(repo, git_dir, current, result, nil, { operation = "stash" })
    Objects.write_index(git_dir, current, repo)
    if commit.parents[3] then
        write_untracked(repo, git_dir, Tree.commit_index(git_dir, commit.parents[3]))
    end
    if #conflicts > 0 then
        error("could not apply stash")
    end
end

function Stash.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_args(args)
    local sub = opts.sub
    if not sub or sub == "push" or sub == "save" then
        local head = Refs.head_oid(git_dir)
        if not head or head == "" then
            error("cannot stash without commits")
        end
        local untracked = opts.include_untracked and Workflow.snapshot_untracked_index(repo, git_dir) or {}
        local current_index = Objects.read_index(git_dir)
        local snapshot, changed_paths = Workflow.snapshot_worktree_index(repo, git_dir, { trust_racy_clean = next(untracked) ~= nil })
        local head_index = Tree.commit_index(git_dir, head)
        if Tree.index_equals(snapshot, head_index) and Tree.index_equals(current_index, head_index) and next(untracked) == nil then
            print("No local changes to save")
            return
        end
        local branch = Refs.current_branch(git_dir) or "detached"
        local message = "WIP on " .. branch .. ": " .. head:sub(1, 7) .. " " .. commit_subject(git_dir, head)
        local index_message = "index on " .. branch .. ": " .. head:sub(1, 7) .. " " .. commit_subject(git_dir, head)
        local parents = { head, write_tree_commit(git_dir, Objects.read_index(git_dir), { head }, index_message) }
        if opts.include_untracked then
            local untracked_message = "untracked files on " .. branch .. ": " .. head:sub(1, 7) .. " " .. commit_subject(git_dir, head)
            parents[#parents + 1] = write_tree_commit(git_dir, untracked, {}, untracked_message)
        end
        local oid = write_tree_commit(git_dir, snapshot, parents, message)
        local previous = Refs.read(git_dir, "refs/stash") or Refs.zero_oid()
        FS.write_file(stash_ref_path(git_dir), oid .. "\n")
        Refs.append_reflog(git_dir, "refs/stash", previous, oid, message)
        local cleanup_paths = {}
        for path in pairs(changed_paths) do cleanup_paths[path] = true end
        for path in pairs(untracked) do cleanup_paths[path] = true end
        for path, entry in pairs(snapshot) do
            if not index_entry_equal(entry, head_index[path]) then
                cleanup_paths[path] = true
            end
        end
        for path in pairs(head_index) do
            if not index_entry_equal(snapshot[path], head_index[path]) then
                cleanup_paths[path] = true
            end
        end
        for path, entry in pairs(current_index) do
            if not index_entry_equal(entry, head_index[path]) then
                cleanup_paths[path] = true
            end
        end
        for path in pairs(head_index) do
            if not index_entry_equal(current_index[path], head_index[path]) then
                cleanup_paths[path] = true
            end
        end
        reset_stashed_paths(repo, git_dir, cleanup_paths, head_index)
        print("Saved working directory and index state " .. message)
        return
    end
    if sub == "list" then
        local stack = read_stack(git_dir)
        for i = #stack, 1, -1 do
            local label = "stash@{" .. tostring(#stack - i) .. "}"
            local message = stack[i].message
            if message == "" then
                message = commit_subject(git_dir, stack[i].oid)
            end
            print(label .. ": " .. message)
        end
        return
    end
    if sub == "apply" or sub == "pop" then
        local stack = read_stack(git_dir)
        if #stack == 0 then
            error("No stash entries found.")
        end
        local position = stack_position(stack, opts.selector)
        local entry = stack[position]
        apply_stash(repo, git_dir, entry.oid)
        if sub == "pop" then
            local label = "stash@{" .. tostring(#stack - position) .. "}"
            table.remove(stack, position)
            write_stack(git_dir, stack)
            print("Dropped " .. label .. " (" .. entry.oid .. ")")
        end
        return
    end
    if sub == "drop" then
        local stack = read_stack(git_dir)
        if #stack == 0 then
            error("No stash entries found.")
        end
        local position = stack_position(stack, opts.selector)
        local entry = stack[position]
        local label = "stash@{" .. tostring(#stack - position) .. "}"
        table.remove(stack, position)
        write_stack(git_dir, stack)
        print("Dropped " .. label .. " (" .. entry.oid .. ")")
        return
    end
    if sub == "clear" then
        write_stack(git_dir, {})
        return
    end
    error("usage: git stash [push|list|apply|pop|drop|clear]")
end

function Stash.cli(argv, env)
    Stash.run(argv, env.cwd)
end

return Stash
