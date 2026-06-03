local LsTree = loadModule("lib.command.ls_tree")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Util = loadModule("lib.util")

local Show = {}

function Show.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local rev = "HEAD"
    for _, arg in ipairs(args or {}) do
        if arg:sub(1, 1) ~= "-" then
            rev = arg
            break
        end
    end
    local oid, kind, content = Revision.resolve_object(git_dir, rev)
    if kind == "commit" then
        local commit = Objects.parse_commit(content)
        print("commit " .. oid)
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
