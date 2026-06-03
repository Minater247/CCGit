local ConfigStore = loadModule("lib.config_store")
local FS = loadModule("lib.fs")
local Pattern = loadModule("lib.pattern")
local Util = loadModule("lib.util")

local Ignore = {}

local function read_pattern_lines(path, source, base)
    local rows = {}
    if not FS.exists(path) then
        return rows
    end
    local line_no = 0
    for _, line in ipairs(Util.split_lines(FS.read_file(path))) do
        line_no = line_no + 1
        local trimmed = line:gsub("[ \t]+$", "")
        if trimmed ~= "" and not trimmed:match("^#") then
            rows[#rows + 1] = { source = source, line = line_no, pattern = trimmed, base = base or "" }
        end
    end
    return rows
end

local function append_rows(out, rows)
    for _, row in ipairs(rows) do
        out[#out + 1] = row
    end
end

local function parent_dirs(path)
    local dirs = { "" }
    local current = ""
    local dir = path:match("^(.*)/[^/]+$")
    if not dir then
        return dirs
    end
    for part in dir:gmatch("[^/]+") do
        current = current == "" and part or (current .. "/" .. part)
        dirs[#dirs + 1] = current
    end
    return dirs
end

local function resolve_config_path(path)
    if not path or path == "" then
        return nil
    end
    if path:sub(1, 1) == "/" then
        return path
    end
    if path:sub(1, 2) == "~/" then
        return shell.resolve("/") .. path:sub(2)
    end
    return shell.resolve(path)
end

function Ignore.patterns(repo, git_dir, path)
    local rows = {}
    local excludes_file = resolve_config_path(ConfigStore.get(git_dir, "core.excludesFile"))
    if excludes_file then
        append_rows(rows, read_pattern_lines(excludes_file, excludes_file, ""))
    end
    if git_dir then
        append_rows(rows, read_pattern_lines(FS.path_join(git_dir, "info", "exclude"), ".git/info/exclude", ""))
    end
    for _, dir in ipairs(parent_dirs(path)) do
        local ignore_path = dir == "" and FS.path_join(repo, ".gitignore") or FS.path_join(repo, dir, ".gitignore")
        local source = dir == "" and ".gitignore" or (dir .. "/.gitignore")
        append_rows(rows, read_pattern_lines(ignore_path, source, dir))
    end
    return rows
end

local function pattern_matches(row, path)
    local subpath = path
    if row.base and row.base ~= "" then
        local prefix = row.base .. "/"
        if path:sub(1, #prefix) ~= prefix then
            return false
        end
        subpath = path:sub(#prefix + 1)
    end
    local pattern = row.pattern
    local negated = pattern:sub(1, 1) == "!"
    if negated then
        pattern = pattern:sub(2)
    end
    return Pattern.matches_path(pattern, subpath), negated
end

function Ignore.match(repo, git_dir, path)
    local matched
    for _, row in ipairs(Ignore.patterns(repo, git_dir, path)) do
        local ok, negated = pattern_matches(row, path)
        if ok then
            matched = {
                source = row.source,
                line = row.line,
                pattern = row.pattern,
                ignored = not negated,
            }
        end
    end
    return matched
end

function Ignore.ignored(repo, git_dir, path)
    local match = Ignore.match(repo, git_dir, path)
    return match and match.ignored or false
end

return Ignore
