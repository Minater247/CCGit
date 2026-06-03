local Ignore = loadModule("lib.ignore")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local CheckIgnore = {}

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
        local match = (no_index or not index[path]) and Ignore.match(repo, git_dir, path) or nil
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
