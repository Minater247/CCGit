local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Refs = loadModule("lib.refs")

local Revision = {}

function Revision.resolve(git_dir, rev)
    rev = rev or "HEAD"
    if rev == "HEAD" then
        return Refs.head_oid(git_dir)
    end
    local branch = Refs.read(git_dir, "refs/heads/" .. rev)
    if branch then
        return branch
    end
    local full = Refs.read(git_dir, rev)
    if full then
        return full
    end
    local tag = Refs.read(git_dir, "refs/tags/" .. rev)
    if tag then
        return tag
    end
    local remote = Refs.read(git_dir, "refs/remotes/" .. rev)
    if remote then
        return remote
    end
    if rev:match("^%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x$") then
        return rev
    end
    if #rev >= 4 and rev:match("^%x+$") then
        local obj_dir = FS.path_join(git_dir, "objects", rev:sub(1, 2))
        if FS.exists(obj_dir) then
            for _, name in ipairs(FS.list(obj_dir)) do
                local oid = rev:sub(1, 2) .. name
                if oid:sub(1, #rev) == rev then
                    return oid
                end
            end
        end
    end
    error("unknown revision " .. tostring(rev))
end

function Revision.resolve_object(git_dir, rev)
    local oid = Revision.resolve(git_dir, rev or "HEAD")
    local kind, content = Objects.read_loose(git_dir, oid)
    return oid, kind, content
end

function Revision.resolve_tree(git_dir, rev)
    local oid, kind, content = Revision.resolve_object(git_dir, rev or "HEAD")
    if kind == "commit" then
        local commit = Objects.parse_commit(content)
        return commit.tree
    end
    if kind == "tree" then
        return oid
    end
    error(tostring(rev or "HEAD") .. " is not a tree")
end

return Revision
