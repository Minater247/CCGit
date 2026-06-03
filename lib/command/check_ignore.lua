local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Pattern = loadModule("lib.pattern")
local Util = loadModule("lib.util")

local CheckIgnore = {}

local function read_pattern_lines(path, source)
    local rows = {}
    if not FS.exists(path) then
        return rows
    end
    local line_no = 0
    for _, line in ipairs(Util.split_lines(FS.read_file(path))) do
        line_no = line_no + 1
        local trimmed = line:gsub("[ \t]+$", "")
        if trimmed ~= "" and not trimmed:match("^#") then
            rows[#rows + 1] = { source = source, line = line_no, pattern = trimmed }
        end
    end
    return rows
end

local function ignore_match(repo, git_dir, path)
    local rows = read_pattern_lines(FS.path_join(repo, ".gitignore"), ".gitignore")
    local info = read_pattern_lines(FS.path_join(git_dir, "info", "exclude"), ".git/info/exclude")
    for _, row in ipairs(info) do rows[#rows + 1] = row end
    local matched
    for _, row in ipairs(rows) do
        local patt = row.pattern
        local negated = patt:sub(1, 1) == "!"
        if negated then
            patt = patt:sub(2)
        end
        if Pattern.matches_path(patt, path) then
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

function CheckIgnore.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd or ".")
    local verbose = false
    local non_matching = false
    local no_index = false
    local stdin = false
    local nul = false
    local paths = {}
    for _, arg in ipairs(args or {}) do
        if arg == "-v" or arg == "--verbose" then
            verbose = true
        elseif arg == "-n" or arg == "--non-matching" then
            non_matching = true
        elseif arg == "--no-index" then
            no_index = true
        elseif arg == "--stdin" then
            stdin = true
        elseif arg == "-z" then
            nul = true
        elseif arg == "-q" or arg == "--quiet" then
        elseif arg:sub(1, 1) ~= "-" then
            paths[#paths + 1] = arg
        end
    end
    if stdin then
        local data = io.read("*a") or ""
        local pattern = nul and "([^%z]+)" or "([^\n]+)"
        for path in data:gmatch(pattern) do
            paths[#paths + 1] = path:gsub("\r$", "")
        end
    end
    local index = Objects.read_index(git_dir)
    for _, raw_path in ipairs(paths) do
        local path = Util.normalize_path(raw_path)
        local match = (no_index or not index[path]) and ignore_match(repo, git_dir, path) or nil
        if match and match.ignored then
            if verbose then
                print(match.source .. ":" .. tostring(match.line) .. ":" .. match.pattern .. "\t" .. raw_path)
            else
                print(raw_path)
            end
        elseif verbose and non_matching then
            print("::\t" .. raw_path)
        end
    end
end

function CheckIgnore.cli(argv, env)
    CheckIgnore.run(argv, env.cwd)
end

return CheckIgnore
