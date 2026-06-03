local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")

local LsTree = {}

function LsTree.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local recursive = false
    local name_only = false
    local treeish
    for _, arg in ipairs(args or {}) do
        if arg == "-r" then
            recursive = true
        elseif arg == "--name-only" or arg == "--name-status" then
            name_only = true
        elseif arg:sub(1, 1) ~= "-" then
            treeish = treeish or arg
        end
    end
    local entries = {}
    Tree.list_entries(git_dir, Revision.resolve_tree(git_dir, treeish or "HEAD"), "", recursive, entries)
    for _, entry in ipairs(entries) do
        if (not recursive) or entry.type ~= "tree" then
            if name_only then
                print(entry.path)
            else
                print(string.format("%s %s %s\t%s", Tree.mode_for_listing(entry.mode), entry.type, entry.oid, entry.path))
            end
        end
    end
end

function LsTree.cli(argv, env)
    LsTree.run(argv, env.cwd)
end

return LsTree
