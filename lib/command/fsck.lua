local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")

local Fsck = {}

function Fsck.run(cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local seen = {}
    local function check_object(oid)
        if not oid or oid == "" or seen[oid] then
            return
        end
        seen[oid] = true
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind == "commit" then
            local commit = Objects.parse_commit(content)
            check_object(commit.tree)
            for _, parent in ipairs(commit.parents) do
                check_object(parent)
            end
        elseif kind == "tree" then
            for _, entry in ipairs(Objects.parse_tree(content)) do
                check_object(entry.oid)
            end
        elseif kind ~= "blob" and kind ~= "tag" then
            error("unknown object type " .. tostring(kind) .. " for " .. oid)
        end
    end
    local head = Refs.head_oid(git_dir)
    if head and head ~= "" then
        check_object(head)
    end
    for _, ref in ipairs(Refs.collect(git_dir)) do
        check_object(ref.oid)
    end
end

function Fsck.cli(_, env)
    return Fsck.run(env.cwd)
end

return Fsck
