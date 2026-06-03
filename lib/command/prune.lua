local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local Prune = {}

local function mark_reachable_objects(git_dir, roots)
    local seen = {}
    local function mark(oid)
        if not oid or oid == "" or seen[oid] then
            return
        end
        seen[oid] = true
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind == "commit" then
            local commit = Objects.parse_commit(content)
            mark(commit.tree)
            for _, parent in ipairs(commit.parents) do
                mark(parent)
            end
        elseif kind == "tree" then
            for _, entry in ipairs(Objects.parse_tree(content)) do
                mark(entry.oid)
            end
        elseif kind == "tag" then
            mark(content:match("^object (%x+)"))
        elseif kind ~= "blob" then
            error("unknown object type " .. tostring(kind) .. " for " .. oid)
        end
    end
    for _, oid in ipairs(roots or {}) do
        mark(oid)
    end
    return seen
end

local function loose_object_ids(git_dir)
    local out = {}
    local root = FS.path_join(git_dir, "objects")
    if not FS.exists(root) then
        return out
    end
    for _, dir in ipairs(FS.list(root)) do
        if dir:match("^%x%x$") then
            local subdir = FS.path_join(root, dir)
            for _, name in ipairs(FS.list(subdir)) do
                if name:match("^%x+$") then
                    out[#out + 1] = dir .. name
                end
            end
        end
    end
    table.sort(out)
    return out
end

function Prune.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local dry_run = false
    local verbose = false
    local roots = {}
    for _, arg in ipairs(args or {}) do
        if arg == "-n" or arg == "--dry-run" then
            dry_run = true
            verbose = true
        elseif arg == "-v" or arg == "--verbose" then
            verbose = true
        elseif arg == "--progress" then
            error("unsupported prune option: " .. arg)
        elseif arg == "--expire" or arg:match("^%-%-expire=") then
            error("unsupported prune option: " .. arg)
        elseif arg ~= "--" and arg:sub(1, 1) ~= "-" then
            roots[#roots + 1] = Revision.resolve(git_dir, arg)
        end
    end
    local head = Refs.head_oid(git_dir)
    if head and head ~= "" then
        roots[#roots + 1] = head
    end
    for _, ref in ipairs(Refs.collect(git_dir)) do
        roots[#roots + 1] = ref.oid
    end
    for _, entry in pairs(Objects.read_index(git_dir)) do
        roots[#roots + 1] = entry.oid
    end
    local reachable = mark_reachable_objects(git_dir, roots)
    for _, oid in ipairs(loose_object_ids(git_dir)) do
        if not reachable[oid] then
            if verbose then
                print(oid .. " blob")
            end
            if not dry_run then
                FS.delete(FS.path_join(git_dir, "objects", oid:sub(1, 2), oid:sub(3)))
            end
        end
    end
end

function Prune.cli(argv, env)
    return Prune.run(argv, env.cwd)
end

return Prune
