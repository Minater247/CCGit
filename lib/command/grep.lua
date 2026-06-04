local Color = loadModule("lib.color")
local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local Grep = {}

local function parse_grep_args(args)
    local opts = {
        color = nil,
        values = {},
    }
    local path_mode = false
    for _, arg in ipairs(args) do
        if path_mode then
            opts.values[#opts.values + 1] = arg
        elseif arg == "--" then
            path_mode = true
        elseif arg == "--color" then
            opts.color = "always"
        elseif arg == "--no-color" then
            opts.color = "never"
        elseif arg:match("^%-%-color=") then
            opts.color = arg:match("=(.+)$")
        elseif arg:sub(1, 1) ~= "-" then
            opts.values[#opts.values + 1] = arg
        end
    end
    return opts
end

function Grep.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_grep_args(args)
    local pattern = opts.values[1]
    if not pattern then
        error("usage: git grep <pattern>")
    end
    local use_color = Color.enabled(git_dir, "grep", opts.color)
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
                    Color.print(use_color, "grep_match", p .. ":" .. line)
                end
            end
        end
    end
end

function Grep.cli(argv, env)
    Grep.run(argv, env.cwd)
end

return Grep
