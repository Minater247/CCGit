local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local Grep = {}

function Grep.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd or ".")
    local pattern
    for _, arg in ipairs(args or {}) do
        if arg:sub(1, 1) ~= "-" and not pattern then
            pattern = arg
        end
    end
    if not pattern then
        error("usage: git grep <pattern>")
    end
    local rows = {}
    for p in pairs(Objects.read_index(git_dir)) do
        rows[#rows + 1] = p
    end
    table.sort(rows)
    for _, p in ipairs(rows) do
        local full = FS.path_join(repo, p)
        if FS.exists(full) then
            for _, line in ipairs(Util.split_lines(FS.read_file(full))) do
                if line:find(pattern) then
                    print(p .. ":" .. line)
                end
            end
        end
    end
end

function Grep.cli(argv, env)
    Grep.run(argv, env.cwd)
end

return Grep
