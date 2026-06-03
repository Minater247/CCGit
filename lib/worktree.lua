local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Pattern = loadModule("lib.pattern")
local Progress = loadModule("lib.progress")
local Util = loadModule("lib.util")

local Worktree = {}

local function read_pattern_lines(path)
    local rows = {}
    if not FS.exists(path) then
        return rows
    end
    for _, line in ipairs(Util.split_lines(FS.read_file(path))) do
        local trimmed = line:gsub("[ \t]+$", "")
        if trimmed ~= "" and not trimmed:match("^#") then
            rows[#rows + 1] = trimmed
        end
    end
    return rows
end

function Worktree.ignore_match(repo, git_dir, path)
    local rows = read_pattern_lines(FS.path_join(repo, ".gitignore"))
    if git_dir then
        for _, row in ipairs(read_pattern_lines(FS.path_join(git_dir, "info", "exclude"))) do
            rows[#rows + 1] = row
        end
    end
    local ignored = false
    for _, pattern in ipairs(rows) do
        local patt = pattern
        local negated = patt:sub(1, 1) == "!"
        if negated then
            patt = patt:sub(2)
        end
        if Pattern.matches_path(patt, path) then
            ignored = not negated
        end
    end
    return ignored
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
