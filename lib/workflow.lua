local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")
local Worktree = loadModule("lib.worktree")

local Workflow = {}

function Workflow.union_paths(...)
    local seen = {}
    local rows = {}
    for i = 1, select("#", ...) do
        local map = select(i, ...)
        for path in pairs(map) do
            if not seen[path] then
                seen[path] = true
                rows[#rows + 1] = path
            end
        end
    end
    table.sort(rows)
    return rows
end

local function entry_oid(entry)
    return entry and entry.oid or nil
end

local function entry_content(git_dir, entry)
    if not entry then
        return ""
    end
    local kind, content = Objects.read_loose(git_dir, entry.oid)
    if kind ~= "blob" then
        return ""
    end
    return content
end

function Workflow.apply_three_way(git_dir, base_index, ours_index, theirs_index)
    local result = {}
    local conflicts = {}
    for _, path in ipairs(Workflow.union_paths(base_index, ours_index, theirs_index)) do
        local base = base_index[path]
        local ours = ours_index[path]
        local theirs = theirs_index[path]
        if entry_oid(ours) == entry_oid(theirs) then
            result[path] = ours
        elseif entry_oid(base) == entry_oid(ours) then
            result[path] = theirs
        elseif entry_oid(base) == entry_oid(theirs) then
            result[path] = ours
        else
            local conflict = "<<<<<<< HEAD\n"
                .. entry_content(git_dir, ours)
                .. "=======\n"
                .. entry_content(git_dir, theirs)
                .. ">>>>>>> MERGE_HEAD\n"
            local oid = Objects.write_loose(git_dir, "blob", conflict)
            result[path] = { mode = (ours and ours.mode) or (theirs and theirs.mode) or "100644", oid = oid }
            conflicts[#conflicts + 1] = path
        end
    end
    return result, conflicts
end

function Workflow.apply_commit_delta(repo, git_dir, commit_oid, reverse, no_commit)
    local kind, content = Objects.read_loose(git_dir, commit_oid)
    if kind ~= "commit" then
        error(commit_oid .. " is not a commit")
    end
    local commit = Objects.parse_commit(content)
    local parent = commit.parents[1]
    if not parent then
        error("cannot apply root commit")
    end
    local before = Tree.commit_index(git_dir, reverse and commit_oid or parent)
    local after = Tree.commit_index(git_dir, reverse and parent or commit_oid)
    local current = Objects.read_index(git_dir)
    local result = {}
    for path, entry in pairs(current) do
        result[path] = { mode = entry.mode, oid = entry.oid }
    end
    local conflicts = {}
    for _, path in ipairs(Workflow.union_paths(before, after)) do
        local old = before[path]
        local new = after[path]
        local cur = current[path]
        if entry_oid(old) == entry_oid(new) then
        elseif entry_oid(cur) == entry_oid(old) then
            result[path] = new
        elseif entry_oid(cur) == entry_oid(new) then
            result[path] = cur
        else
            local conflict = "<<<<<<< HEAD\n"
                .. entry_content(git_dir, cur)
                .. "=======\n"
                .. entry_content(git_dir, new)
                .. ">>>>>>> " .. commit_oid:sub(1, 7) .. "\n"
            local oid = Objects.write_loose(git_dir, "blob", conflict)
            result[path] = { mode = (cur and cur.mode) or (new and new.mode) or "100644", oid = oid }
            conflicts[#conflicts + 1] = path
        end
    end
    Tree.write_index_to_worktree(repo, git_dir, current, result, nil, { operation = reverse and "revert" or "cherry-pick" })
    if #conflicts > 0 then
        error("could not apply " .. commit_oid:sub(1, 7))
    end
    if not no_commit then
        local head = Refs.head_oid(git_dir)
        local subject = commit.message:match("([^\n]+)") or commit_oid:sub(1, 7)
        local message = reverse and ("Revert \"" .. subject .. "\"") or subject
        local tree = Tree.from_index(git_dir, result, "")
        local oid = Objects.write_commit(git_dir, tree, { head }, message, {})
        Refs.update_head(git_dir, oid, (reverse and "revert: " or "cherry-pick: ") .. message)
        Objects.checkout_commit(repo, oid, nil, { prechecked = true })
        print("[" .. (Refs.current_branch(git_dir) or "detached HEAD") .. " " .. oid:sub(1, 7) .. "] " .. message)
        return oid
    end
end

function Workflow.snapshot_worktree_index(repo, git_dir)
    local index = {}
    local tracked = Objects.read_index(git_dir)
    local files = {}
    Worktree.list_files(repo, "", files, nil, { git_dir = git_dir, index = tracked })
    for _, path in ipairs(files) do
        index[path] = {
            mode = "100644",
            oid = Objects.write_loose(git_dir, "blob", FS.read_file(FS.path_join(repo, path))),
        }
    end
    return index
end

return Workflow
