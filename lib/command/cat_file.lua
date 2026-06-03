local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")
local Util = loadModule("lib.util")

local CatFile = {}

function CatFile.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local mode
    local rev
    for _, arg in ipairs(args or {}) do
        if arg == "-t" or arg == "-s" or arg == "-p" then
            mode = arg
        elseif arg:sub(1, 1) ~= "-" then
            rev = arg
        end
    end
    if not mode or not rev then
        error("usage: git cat-file (-t|-s|-p) <object>")
    end
    local _, kind, content = Revision.resolve_object(git_dir, rev)
    if mode == "-t" then
        print(kind)
    elseif mode == "-s" then
        print(tostring(#content))
    elseif kind == "tree" then
        local entries = {}
        Tree.list_entries(git_dir, Revision.resolve(git_dir, rev), "", false, entries)
        for _, entry in ipairs(entries) do
            print(string.format("%s %s %s\t%s", Tree.mode_for_listing(entry.mode), entry.type, entry.oid, entry.path))
        end
    else
        for _, line in ipairs(Util.split_lines(content:gsub("\n$", ""))) do
            print(line)
        end
    end
end

function CatFile.cli(argv, env)
    CatFile.run(argv, env.cwd)
end

return CatFile
