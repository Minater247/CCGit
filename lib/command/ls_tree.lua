local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")

local LsTree = {}

function LsTree.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local recursive = false
    local name_only = false
    local long = false
    local object_only = false
    local directories_only = false
    local abbrev
    local treeish
    local paths = {}
    for _, arg in ipairs(args) do
        if arg == "-r" then
            recursive = true
        elseif arg == "--name-only" or arg == "--name-status" then
            name_only = true
        elseif arg == "-l" or arg == "--long" then
            long = true
        elseif arg == "--object-only" then
            object_only = true
        elseif arg == "-d" then
            directories_only = true
        elseif arg == "--abbrev" then
            abbrev = 7
        elseif arg:match("^%-%-abbrev=") then
            abbrev = tonumber(arg:match("=(%d+)$")) or 7
        elseif arg:sub(1, 1) ~= "-" then
            if not treeish then
                treeish = arg
            else
                paths[#paths + 1] = (arg:gsub("/+$", ""))
            end
        end
    end
    local entries = {}
    Tree.list_entries(git_dir, Revision.resolve_tree(git_dir, treeish or "HEAD"), "", true, entries)
    local function include(entry)
        if #paths == 0 then
            if directories_only then
                return entry.type == "tree" and not entry.path:find("/", 1, true)
            elseif recursive then
                return entry.type ~= "tree"
            end
            return not entry.path:find("/", 1, true)
        end
        for _, path in ipairs(paths) do
            if directories_only then
                if entry.type == "tree" and entry.path == path then
                    return true
                end
            elseif recursive then
                if entry.path == path and entry.type ~= "tree" then
                    return true
                end
                if entry.path:sub(1, #path + 1) == path .. "/" and entry.type ~= "tree" then
                    return true
                end
            elseif entry.path == path then
                return true
            end
        end
        return false
    end
    for _, entry in ipairs(entries) do
        if include(entry) then
            local oid = abbrev and entry.oid:sub(1, abbrev) or entry.oid
            if name_only then
                print(entry.path)
            elseif object_only then
                print(oid)
            elseif long then
                local size = "-"
                if entry.type == "blob" then
                    size = tostring(#select(2, Objects.read_loose(git_dir, entry.oid)))
                end
                print(string.format("%s %s %s %7s\t%s", Tree.mode_for_listing(entry.mode), entry.type, oid, size, entry.path))
            else
                print(string.format("%s %s %s\t%s", Tree.mode_for_listing(entry.mode), entry.type, oid, entry.path))
            end
        end
    end
end

function LsTree.cli(argv, env)
    LsTree.run(argv, env.cwd)
end

return LsTree
