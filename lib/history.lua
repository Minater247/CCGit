local Objects = loadModule("lib.objects")

local History = {}

function History.is_ancestor(git_dir, maybe_ancestor, oid)
    if not maybe_ancestor or maybe_ancestor == "" then
        return true
    end
    if not oid or oid == "" then
        return false
    end
    if maybe_ancestor == oid then
        return true
    end
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        return false
    end
    for _, parent in ipairs(Objects.parse_commit(content).parents) do
        if History.is_ancestor(git_dir, maybe_ancestor, parent) then
            return true
        end
    end
    return false
end

function History.merge_base(git_dir, left, right)
    local right_ancestors = {}
    local function mark(oid)
        if not oid or oid == "" or right_ancestors[oid] then
            return
        end
        right_ancestors[oid] = true
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind == "commit" then
            for _, parent in ipairs(Objects.parse_commit(content).parents) do
                mark(parent)
            end
        end
    end
    mark(right)
    local found
    local function walk(oid)
        if found or not oid or oid == "" then
            return
        end
        if right_ancestors[oid] then
            found = oid
            return
        end
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind == "commit" then
            for _, parent in ipairs(Objects.parse_commit(content).parents) do
                walk(parent)
            end
        end
    end
    walk(left)
    return found
end

return History
