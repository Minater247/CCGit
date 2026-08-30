local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Progress = loadModule("lib.progress")
local Util = loadModule("lib.util")
local WorktreeState = loadModule("lib.worktree_state")

local Tree = {}

function Tree.object_type_from_mode(mode)
    if mode == "40000" then
        return "tree"
    end
    if mode == "120000" then
        return "blob"
    end
    if mode == "160000" then
        return "commit"
    end
    return "blob"
end

function Tree.mode_for_listing(mode)
    if mode == "40000" then
        return "040000"
    end
    return mode
end

function Tree.list_entries(git_dir, tree_oid, prefix, recursive, out, progress)
    local kind, content = Objects.read_loose(git_dir, tree_oid)
    if kind ~= "tree" then
        error(tree_oid .. " is not a tree")
    end
    for _, entry in ipairs(Objects.parse_tree(content)) do
        local path = prefix == "" and entry.name or (prefix .. "/" .. entry.name)
        local obj_type = Tree.object_type_from_mode(entry.mode)
        out[#out + 1] = {
            mode = entry.mode,
            type = obj_type,
            oid = entry.oid,
            path = path,
        }
        if recursive and obj_type == "tree" then
            Tree.list_entries(git_dir, entry.oid, path, recursive, out, progress)
        end
        Progress.maybe(progress or Tree)
    end
end

function Tree.to_index(git_dir, tree_oid, prefix, out, progress)
    out = out or {}
    local kind, content = Objects.read_loose(git_dir, tree_oid)
    if kind ~= "tree" then
        error(tree_oid .. " is not a tree")
    end
    for _, entry in ipairs(Objects.parse_tree(content)) do
        local path = prefix == "" and entry.name or (prefix .. "/" .. entry.name)
        if entry.mode == "40000" then
            Tree.to_index(git_dir, entry.oid, path, out, progress)
        else
            out[path] = { mode = entry.mode, oid = entry.oid }
        end
        Progress.maybe(progress or Tree)
    end
    return out
end

function Tree.commit_index(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        error(oid .. " is not a commit")
    end
    return Tree.to_index(git_dir, Objects.parse_commit(content).tree, "", {})
end

function Tree.index_equals(a, b)
    for path, entry in pairs(a) do
        local other = b[path]
        if not other or other.oid ~= entry.oid or other.mode ~= entry.mode then
            return false
        end
    end
    for path in pairs(b) do
        if not a[path] then
            return false
        end
    end
    return true
end

local function same_index_entry(a, b)
    if not a and not b then
        return true
    end
    if not a or not b then
        return false
    end
    return a.oid == b.oid and a.mode == b.mode
end

local function collect_target_blobs(git_dir, index)
    local blobs = {}
    for path, entry in pairs(index) do
        local kind, content = Objects.read_loose(git_dir, entry.oid)
        if kind ~= "blob" then
            error(path .. " is not a blob")
        end
        blobs[path] = content
    end
    return blobs
end

local function sorted_unique(paths)
    local out = {}
    local seen = {}
    for _, path in ipairs(paths) do
        if not seen[path] then
            out[#out + 1] = path
            seen[path] = true
        end
    end
    table.sort(out)
    return out
end

local function overwrite_abort_message(operation, local_changes, untracked)
    local parts = {}
    operation = operation or "operation"
    if #local_changes > 0 then
        parts[#parts + 1] = "error: Your local changes to the following files would be overwritten by " .. operation .. ":"
        parts[#parts + 1] = "\t" .. table.concat(sorted_unique(local_changes), "\n\t")
        parts[#parts + 1] = "Please commit your changes or stash them before you proceed."
    end
    if #untracked > 0 then
        parts[#parts + 1] = "error: The following untracked working tree files would be overwritten by " .. operation .. ":"
        parts[#parts + 1] = "\t" .. table.concat(sorted_unique(untracked), "\n\t")
        parts[#parts + 1] = "Please move or remove them before you proceed."
    end
    parts[#parts + 1] = "Aborting"
    return table.concat(parts, "\n")
end

function Tree.worktree_write_conflicts(repo, old_index, new_index)
    local local_changes = {}
    local untracked = {}
    local index_modified = WorktreeState.index_modified(FS.path_join(repo, ".git"))

    local function changed_from_index(path, entry)
        local state = WorktreeState.state(repo, path, entry, index_modified)
        if state == "deleted" or state == "modified" then
            return true
        end
        if state == "check" then
            return WorktreeState.oid(repo, path) ~= entry.oid
        end
        return false
    end

    for path, entry in pairs(old_index) do
        if changed_from_index(path, entry) then
            local_changes[#local_changes + 1] = path
        end
    end

    for path in pairs(new_index) do
        if not old_index[path] and FS.exists(FS.path_join(repo, path)) then
            untracked[#untracked + 1] = path
        elseif old_index[path] and not same_index_entry(old_index[path], new_index[path]) then
            if changed_from_index(path, old_index[path]) then
                local_changes[#local_changes + 1] = path
            end
        end
    end

    return sorted_unique(local_changes), sorted_unique(untracked)
end

function Tree.assert_worktree_write_safe(repo, old_index, new_index, operation)
    local local_changes, untracked = Tree.worktree_write_conflicts(repo, old_index, new_index)
    if #local_changes > 0 or #untracked > 0 then
        error(overwrite_abort_message(operation, local_changes, untracked), 0)
    end
end

function Tree.write_index_to_worktree(repo, git_dir, old_index, new_index, progress, opts)
    opts = opts or {}
    if not opts.force and not opts.prechecked then
        Tree.assert_worktree_write_safe(repo, old_index, new_index, opts.operation)
    end
    local blobs = collect_target_blobs(git_dir, new_index)
    for path in pairs(old_index) do
        if not new_index[path] then
            local full = FS.path_join(repo, path)
            if FS.exists(full) and not FS.isDir(full) then
                FS.delete(full)
                FS.prune_empty_dirs(repo, path)
            end
        end
        Progress.maybe(progress or Tree)
    end
    local index_modified = WorktreeState.index_modified(git_dir)
    for path, entry in pairs(new_index) do
        local needs_write = not same_index_entry(old_index[path], entry)
        if not needs_write then
            local full = FS.path_join(repo, path)
            if not FS.exists(full) or FS.isDir(full) then
                needs_write = true
            else
                needs_write = WorktreeState.changed(repo, path, old_index[path] or entry, index_modified)
            end
        end
        if needs_write then
            FS.clear_obstruction(repo, path)
            FS.write_file(FS.path_join(repo, path), blobs[path])
        end
        entry._refresh_stat = true
        Progress.maybe(progress or Tree)
    end
    Objects.write_index(git_dir, new_index, repo)
end

function Tree.oid_from_index(index, prefix)
    local children = {}
    for p, e in pairs(index) do
        if prefix == "" or p:sub(1, #prefix + 1) == prefix .. "/" then
            local rest = prefix == "" and p or p:sub(#prefix + 2)
            local head = rest:match("^([^/]+)/.+$")
            if head then
                children[head] = children[head] or { mode = "40000", children = true }
            elseif rest ~= "" then
                children[rest] = { mode = e.mode, oid = e.oid }
            end
        end
    end
    local rows = {}
    for name, e in pairs(children) do
        if e.children then
            local child_prefix = prefix == "" and name or (prefix .. "/" .. name)
            e.oid = Tree.oid_from_index(index, child_prefix)
        end
        rows[#rows + 1] = { name = name, mode = e.mode, oid = e.oid }
    end
    table.sort(rows, Objects.tree_entry_less)
    local parts = {}
    for _, e in ipairs(rows) do
        parts[#parts + 1] = e.mode .. " " .. e.name .. "\0" .. Util.hex_to_bin(e.oid)
    end
    local content = table.concat(parts)
    return Objects.object_oid("tree", content), content
end

local function new_index_tree_node()
    return { files = {}, dirs = {} }
end

local function index_tree_add(node, path, entry)
    if (entry.stage or 0) > 0 then
        error("fatal: cannot write a tree from an index with unmerged entries", 0)
    end
    local parts = {}
    for part in path:gmatch("[^/]+") do
        parts[#parts + 1] = part
    end
    for i = 1, #parts - 1 do
        local name = parts[i]
        node.dirs[name] = node.dirs[name] or new_index_tree_node()
        node = node.dirs[name]
    end
    node.files[parts[#parts]] = { mode = entry.mode, oid = entry.oid }
end

local function compute_index_tree_oid(node)
    local rows = {}
    for name in pairs(node.dirs) do
        if node.files[name] then
            error("fatal: index holds both a file and a directory at '" .. name .. "'", 0)
        end
    end
    for name, child in pairs(node.dirs) do
        child.oid = compute_index_tree_oid(child)
        rows[#rows + 1] = { name = name, mode = "40000", oid = child.oid, child = child }
    end
    for name, entry in pairs(node.files) do
        rows[#rows + 1] = { name = name, mode = entry.mode, oid = entry.oid, entry = entry }
    end
    table.sort(rows, Objects.tree_entry_less)
    node.rows = rows
    local parts = {}
    for _, row in ipairs(rows) do
        parts[#parts + 1] = row.mode .. " " .. row.name .. "\0" .. Util.hex_to_bin(row.oid)
    end
    node.oid = Objects.object_oid("tree", table.concat(parts))
    return node.oid
end

function Tree.index_tree(index)
    local root = new_index_tree_node()
    for path, entry in pairs(index) do
        index_tree_add(root, path, entry)
        Progress.maybe(Tree)
    end
    compute_index_tree_oid(root)
    return root
end

local function subindex(index, prefix)
    if not prefix or prefix == "" then
        return index
    end
    local out = {}
    for path, entry in pairs(index) do
        if path:sub(1, #prefix + 1) == prefix .. "/" then
            out[path:sub(#prefix + 2)] = entry
        end
    end
    return out
end

local function write_index_tree_node(git_dir, node)
    local parts = {}
    for _, row in ipairs(node.rows or {}) do
        local oid = row.oid
        if row.child then
            oid = write_index_tree_node(git_dir, row.child)
        end
        parts[#parts + 1] = row.mode .. " " .. row.name .. "\0" .. Util.hex_to_bin(oid)
        Progress.maybe(Tree)
    end
    return Objects.write_loose(git_dir, "tree", table.concat(parts))
end

function Tree.write_index_tree(git_dir, index, prefix)
    return write_index_tree_node(git_dir, Tree.index_tree(subindex(index, prefix or "")))
end

function Tree.from_index(git_dir, index, prefix)
    return Tree.write_index_tree(git_dir, index, prefix)
end

local function tree_entries_by_name(git_dir, tree_oid)
    local out = {}
    if not tree_oid then
        return out
    end
    local kind, content = Objects.read_loose(git_dir, tree_oid)
    if kind ~= "tree" then
        error(tree_oid .. " is not a tree")
    end
    for _, entry in ipairs(Objects.parse_tree(content)) do
        out[entry.name] = entry
    end
    return out
end

local function path_join(prefix, name)
    return prefix == "" and name or (prefix .. "/" .. name)
end

local function mark_index_tree(node, prefix, out, code)
    for _, row in ipairs(node.rows or {}) do
        local path = path_join(prefix, row.name)
        if row.child then
            mark_index_tree(row.child, path, out, code)
        else
            out[path] = code
        end
    end
end

local function mark_git_tree(git_dir, tree_oid, prefix, out, code)
    if not tree_oid then
        return
    end
    for _, entry in ipairs(Objects.parse_tree(select(2, Objects.read_loose(git_dir, tree_oid)))) do
        local path = path_join(prefix, entry.name)
        if entry.mode == "40000" then
            mark_git_tree(git_dir, entry.oid, path, out, code)
        else
            out[path] = code
        end
    end
end

local function diff_index_node_to_tree(git_dir, node, tree_oid, prefix, out)
    if tree_oid and node.oid == tree_oid then
        return
    end
    local head = tree_entries_by_name(git_dir, tree_oid)
    local names = {}
    for name in pairs(head) do names[name] = true end
    for name in pairs(node.dirs) do names[name] = true end
    for name in pairs(node.files) do names[name] = true end

    local sorted = {}
    for name in pairs(names) do sorted[#sorted + 1] = name end
    table.sort(sorted)
    for _, name in ipairs(sorted) do
        local path = path_join(prefix, name)
        local child = node.dirs[name]
        local file = node.files[name]
        local old = head[name]
        if child then
            if old and old.mode == "40000" then
                diff_index_node_to_tree(git_dir, child, old.oid, path, out)
            else
                if old then
                    out[path] = "D"
                end
                mark_index_tree(child, path, out, "A")
            end
        elseif file then
            if not old then
                out[path] = "A"
            elseif old.mode == "40000" then
                mark_git_tree(git_dir, old.oid, path, out, "D")
                out[path] = "A"
            elseif old.oid ~= file.oid or old.mode ~= file.mode then
                out[path] = "M"
            end
        elseif old then
            if old.mode == "40000" then
                mark_git_tree(git_dir, old.oid, path, out, "D")
            else
                out[path] = "D"
            end
        end
        Progress.maybe(Tree)
    end
end

function Tree.diff_index_to_tree(git_dir, index, tree_oid)
    local root = Tree.index_tree(index)
    local out = {}
    diff_index_node_to_tree(git_dir, root, tree_oid, "", out)
    return out, root.oid
end

function Tree.has_path_under(git_dir, tree_oid, rel)
    if not tree_oid or rel == "" then
        return tree_oid ~= nil
    end
    local current_oid = tree_oid
    local parts = {}
    for part in rel:gmatch("[^/]+") do
        parts[#parts + 1] = part
    end
    for i, part in ipairs(parts) do
        local found
        for _, entry in ipairs(Objects.parse_tree(select(2, Objects.read_loose(git_dir, current_oid)))) do
            if entry.name == part then
                found = entry
                break
            end
        end
        if not found then
            return false
        end
        if i == #parts then
            return true
        end
        if found.mode ~= "40000" then
            return false
        end
        current_oid = found.oid
    end
    return false
end

function Tree.lookup(git_dir, tree_oid, path)
    local head, tail = path:match("^([^/]+)/(.+)$")
    local name = head or path
    local kind, content = Objects.read_loose(git_dir, tree_oid)
    if kind ~= "tree" then
        return nil
    end
    for _, entry in ipairs(Objects.parse_tree(content)) do
        if entry.name == name then
            if tail then
                return Tree.lookup(git_dir, entry.oid, tail)
            end
            return entry
        end
    end
end

return Tree
