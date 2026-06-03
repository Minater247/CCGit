local FS = loadModule("lib.fs")
local Ignore = loadModule("lib.ignore")
local Objects = loadModule("lib.objects")
local Progress = loadModule("lib.progress")
local Util = loadModule("lib.util")

local Worktree = {}

function Worktree.ignore_match(repo, git_dir, path)
    return Ignore.ignored(repo, git_dir, path)
end

local function is_ignored(repo, git_dir, path, tracked)
    return not tracked and Worktree.ignore_match(repo, git_dir, path)
end

local function has_tracked_under(index, rel)
    local prefix = rel == "" and "" or (rel .. "/")
    for path in pairs(index or {}) do
        if path:sub(1, #prefix) == prefix then
            return true
        end
    end
    return false
end

local function remove_missing_under(repo, index, rel)
    local prefix = (rel == "" or rel == ".") and "" or (rel .. "/")
    for path in pairs(index or {}) do
        if (prefix == "" or path:sub(1, #prefix) == prefix) and not FS.exists(FS.path_join(repo, path)) then
            index[path] = nil
        end
    end
end

function Worktree.list_files(root, prefix, out, progress, opts)
    opts = opts or {}
    local git_dir = opts.git_dir or FS.path_join(root, ".git")
    local index = opts.index or {}
    for _, name in ipairs(FS.list(FS.path_join(root, prefix))) do
        if not (prefix == "" and (name == ".git" or name == "rom")) then
            local rel = prefix == "" and name or (prefix .. "/" .. name)
            local full = FS.path_join(root, rel)
            local tracked = index[rel] ~= nil or (FS.isDir(full) and has_tracked_under(index, rel))
            if not is_ignored(root, git_dir, rel, tracked) then
                if FS.isDir(full) then
                    Worktree.list_files(root, rel, out, progress, opts)
                else
                    out[#out + 1] = rel
                end
            end
        end
        Progress.maybe(progress or Worktree)
    end
end

function Worktree.add_path(repo, git_dir, index, rel, progress)
    rel = Util.normalize_path(rel)
    if rel == "" or rel == "." then
        local files = {}
        Worktree.list_files(repo, "", files, progress, { git_dir = git_dir, index = index })
        for _, p in ipairs(files) do
            Worktree.add_path(repo, git_dir, index, p, progress)
        end
        remove_missing_under(repo, index, "")
        return
    end
    local full = FS.path_join(repo, rel)
    if not index[rel] and not (FS.isDir(full) and has_tracked_under(index, rel))
        and Worktree.ignore_match(repo, git_dir, rel) then
        return
    end
    if FS.isDir(full) then
        for _, name in ipairs(FS.list(full)) do
            Worktree.add_path(repo, git_dir, index, rel .. "/" .. name, progress)
        end
        remove_missing_under(repo, index, rel)
        return
    end
    if not FS.exists(full) then
        index[rel] = nil
        return
    end
    local content = FS.read_file(full)
    local oid = Objects.write_loose(git_dir, "blob", content)
    index[rel] = { mode = "100644", oid = oid, size = #content }
end

return Worktree
