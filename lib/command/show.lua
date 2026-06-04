local Color = loadModule("lib.color")
local LsTree = loadModule("lib.command.ls_tree")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Util = loadModule("lib.util")

local Show = {}

local function parse_show_args(args)
    local opts = {
        color = nil,
        rev = "HEAD",
    }
    for _, arg in ipairs(args) do
        if arg == "--color" then
            opts.color = "always"
        elseif arg == "--no-color" then
            opts.color = "never"
        elseif arg:match("^%-%-color=") then
            opts.color = arg:match("=(.+)$")
        elseif arg:sub(1, 1) ~= "-" then
            opts.rev = arg
            break
        end
    end
    return opts
end

function Show.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local opts = parse_show_args(args)
    local rev = opts.rev
    local use_color = Color.enabled(git_dir, "show", opts.color)
    local oid, kind, content = Revision.resolve_object(git_dir, rev)
    if kind == "commit" then
        local commit = Objects.parse_commit(content)
        Color.print(use_color, "commit", "commit " .. oid)
        print("")
        for _, line in ipairs(Util.split_lines(commit.message:gsub("\n$", ""))) do
            print("    " .. line)
        end
    elseif kind == "tree" then
        LsTree.run({ rev }, cwd)
    else
        for _, line in ipairs(Util.split_lines(content:gsub("\n$", ""))) do
            print(line)
        end
    end
end

function Show.cli(argv, env)
    Show.run(argv, env.cwd)
end

return Show
