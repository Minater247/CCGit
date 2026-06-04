local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Progress = loadModule("lib.progress")
local Util = loadModule("lib.util")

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

    for path, entry in pairs(old_index) do
        local full = FS.path_join(repo, path)
        if not FS.exists(full) or FS.isDir(full) then
            local_changes[#local_changes + 1] = path
        else
            local oid_now = Objects.object_oid("blob", FS.read_file(full))
            if oid_now ~= entry.oid then
                local_changes[#local_changes + 1] = path
            end
        end
    end

    for path in pairs(new_index) do
        if not old_index[path] and FS.exists(FS.path_join(repo, path)) then
            untracked[#untracked + 1] = path
        elseif old_index[path] and not same_index_entry(old_index[path], new_index[path]) then
            local full = FS.path_join(repo, path)
            if FS.exists(full) and not FS.isDir(full) then
                local oid_now = Objects.object_oid("blob", FS.read_file(full))
                if oid_now ~= old_index[path].oid then
                    local_changes[#local_changes + 1] = path
                end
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
    for path in pairs(old_index) do
        if not new_index[path] then
            local full = FS.path_join(repo, path)
            if FS.exists(full) and not FS.isDir(full) then
                FS.delete(full)
            end
        end
        Progress.maybe(progress or Tree)
    end
    for path, entry in pairs(new_index) do
        local kind, content = Objects.read_loose(git_dir, entry.oid)
        if kind ~= "blob" then
            error(path .. " is not a blob")
        end
        FS.write_file(FS.path_join(repo, path), content)
        Progress.maybe(progress or Tree)
    end
    Objects.write_index(git_dir, new_index, repo)
end

function Tree.from_index(git_dir, index, prefix)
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
            e.oid = Tree.from_index(git_dir, index, child_prefix)
        end
        rows[#rows + 1] = { name = name, mode = e.mode, oid = e.oid }
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    local parts = {}
    for _, e in ipairs(rows) do
        parts[#parts + 1] = e.mode .. " " .. e.name .. "\0" .. Util.hex_to_bin(e.oid)
    end
    return Objects.write_loose(git_dir, "tree", table.concat(parts))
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
