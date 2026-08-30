local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")

local Fsck = {}

local valid_modes = {
    ["100644"] = true,
    ["100755"] = true,
    ["120000"] = true,
    ["160000"] = true,
    ["40000"] = true,
}

function Fsck.run(cwd)
    local _, git_dir = Path.require_repo(cwd)
    local seen = {}
    local problems = 0

    local function report(message)
        problems = problems + 1
        print(message)
    end

    local function check_tree(oid, content)
        local parsed, entries = pcall(Objects.parse_tree_raw, content)
        if not parsed then
            report("error in tree " .. oid .. ": malformedTree: " .. tostring(entries))
            return {}
        end
        local names = {}
        local previous_key
        local reported_duplicate = false
        local reported_unsorted = false
        for _, entry in ipairs(entries) do
            local reason = Objects.tree_name_error(entry.name)
            if reason then
                report("error in tree " .. oid .. ": badName: " .. reason)
            end
            if not valid_modes[entry.mode] then
                report("error in tree " .. oid .. ": badFilemode: " .. tostring(entry.mode))
            end
            if names[entry.name] then
                if not reported_duplicate then
                    reported_duplicate = true
                    report("error in tree " .. oid .. ": duplicateEntries: contains duplicate file entries")
                end
            else
                names[entry.name] = true
            end
            local key = Objects.tree_sort_key(entry.name, entry.mode)
            if previous_key and key <= previous_key and not reported_unsorted then
                reported_unsorted = true
                report("error in tree " .. oid .. ": treeNotSorted: not properly sorted")
            end
            previous_key = key
        end
        return entries
    end

    local check_object

    local function check_children(oid, kind, content)
        if kind == "commit" then
            local commit = Objects.parse_commit(content)
            check_object(commit.tree)
            for _, parent in ipairs(commit.parents) do
                check_object(parent)
            end
        elseif kind == "tree" then
            for _, entry in ipairs(check_tree(oid, content)) do
                if entry.mode ~= "160000" then
                    check_object(entry.oid)
                end
            end
        elseif kind == "tag" then
            local target = content:match("object (%x+)")
            if target then
                check_object(target)
            end
        elseif kind ~= "blob" then
            report("error in object " .. oid .. ": badType: unknown object type " .. tostring(kind))
        end
    end

    check_object = function(oid)
        if not oid or oid == "" or seen[oid] then
            return
        end
        seen[oid] = true
        local ok, kind, content = pcall(Objects.read_loose, git_dir, oid)
        if not ok then
            report("missing object " .. oid)
            return
        end
        if Objects.object_oid(kind, content) ~= oid then
            report("error in " .. tostring(kind) .. " " .. oid .. ": hashMismatch: stored object does not hash to its name")
        end
        check_children(oid, kind, content)
    end

    local head = Refs.head_oid(git_dir)
    if head and head ~= "" then
        check_object(head)
    end
    for _, ref in ipairs(Refs.collect(git_dir)) do
        check_object(ref.oid)
    end

    if problems > 0 then
        return 1
    end
    return 0
end

function Fsck.cli(_, env)
    return Fsck.run(env.cwd)
end

return Fsck
