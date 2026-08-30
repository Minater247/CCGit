local Diff = loadModule("lib.command.diff")
local History = loadModule("lib.history")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")

local Cherry = {}

local function commit_subject(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        return ""
    end
    return Objects.parse_commit(content).message:match("([^\n]+)") or ""
end

local function canonical_blob_content(git_dir, entry)
    if not entry then
        return ""
    end
    local kind, content = Objects.read_loose(git_dir, entry.oid)
    if kind ~= "blob" then
        return entry.oid
    end
    return (content:gsub("%s+", ""))
end

local function commit_patch_signature(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        error(oid .. " is not a commit")
    end
    local commit = Objects.parse_commit(content)
    local old_index = commit.parents[1] and Tree.commit_index(git_dir, commit.parents[1]) or {}
    local new_index = Tree.to_index(git_dir, commit.tree, "", {})
    local parts = {}
    for _, change in ipairs(Diff.index_changes(old_index, new_index)) do
        parts[#parts + 1] = table.concat({
            change.status,
            change.path,
            change.old and change.old.mode or "000000",
            change.new and change.new.mode or "000000",
            canonical_blob_content(git_dir, change.old),
            canonical_blob_content(git_dir, change.new),
        }, "\0")
    end
    return table.concat(parts, "\n")
end

local function commits_between(git_dir, head, stop)
    local out = {}
    local seen = {}
    local function walk(oid)
        if not oid or oid == "" or seen[oid] or (stop and History.is_ancestor(git_dir, oid, stop)) then
            return
        end
        seen[oid] = true
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "commit" then
            return
        end
        for _, parent in ipairs(Objects.parse_commit(content).parents) do
            walk(parent)
        end
        out[#out + 1] = oid
    end
    walk(head)
    return out
end

function Cherry.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local verbose = false
    local revs = {}
    for _, arg in ipairs(args) do
        if arg == "-v" then
            verbose = true
        elseif arg:sub(1, 1) ~= "-" then
            revs[#revs + 1] = arg
        end
    end
    local upstream = Revision.resolve_commit(git_dir, revs[1] or "HEAD")
    local head = Revision.resolve_commit(git_dir, revs[2] or "HEAD")
    local limit = revs[3] and Revision.resolve_commit(git_dir, revs[3]) or History.merge_base(git_dir, upstream, head)
    local upstream_sigs = {}
    for _, oid in ipairs(commits_between(git_dir, upstream, limit)) do
        upstream_sigs[commit_patch_signature(git_dir, oid)] = true
    end
    for _, oid in ipairs(commits_between(git_dir, head, limit)) do
        local mark = upstream_sigs[commit_patch_signature(git_dir, oid)] and "-" or "+"
        local line = mark .. " " .. oid
        if verbose then
            line = line .. " " .. commit_subject(git_dir, oid)
        end
        print(line)
    end
end

function Cherry.cli(argv, env)
    Cherry.run(argv, env.cwd)
end

return Cherry
