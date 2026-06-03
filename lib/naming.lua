local Objects = loadModule("lib.objects")
local Progress = loadModule("lib.progress")
local Refs = loadModule("lib.refs")

local Naming = {}

function Naming.ref_short_name(ref)
    return ref:gsub("^refs/heads/", ""):gsub("^refs/tags/", "tags/"):gsub("^refs/remotes/", "remotes/")
end

function Naming.ancestor_distance(git_dir, start, target)
    local queue = { { oid = start, distance = 0 } }
    local seen = {}
    local i = 1
    while queue[i] do
        local item = queue[i]
        i = i + 1
        if item.oid == target then
            return item.distance
        end
        if not seen[item.oid] then
            seen[item.oid] = true
            local ok, kind, content = pcall(Objects.read_loose, git_dir, item.oid)
            if ok and kind == "commit" then
                for _, parent in ipairs(Objects.parse_commit(content).parents) do
                    queue[#queue + 1] = { oid = parent, distance = item.distance + 1 }
                end
            end
        end
        Progress.maybe(Naming)
    end
end

function Naming.name_for_commit(git_dir, oid, tags_only, always)
    local best
    for _, ref in ipairs(Refs.collect(git_dir)) do
        if (not tags_only) or ref.name:match("^refs/tags/") then
            local distance = Naming.ancestor_distance(git_dir, ref.oid, oid)
            local is_tag = ref.name:match("^refs/tags/") ~= nil
            local best_is_tag = best and best.ref:match("^refs/tags/") ~= nil
            if distance and (not best
                or distance < best.distance
                or (distance == best.distance and is_tag and not best_is_tag)
                or (distance == best.distance and is_tag == best_is_tag and ref.name < best.ref)) then
                best = { ref = ref.name, distance = distance }
            end
        end
    end
    if best then
        local name = Naming.ref_short_name(best.ref)
        if tags_only then
            name = name:gsub("^tags/", "")
        end
        if best.distance > 0 then
            name = name .. "~" .. tostring(best.distance)
        end
        return name
    end
    return always and oid:sub(1, 7) or "undefined"
end

return Naming
