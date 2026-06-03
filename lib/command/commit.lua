local Args = loadModule("lib.args")
local ConfigStore = loadModule("lib.config_store")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")
local Worktree = loadModule("lib.worktree")

local Commit = {}

local function no_changes(git_dir, head, index)
    if not head or head == "" then
        return next(index) == nil
    end
    return Tree.index_equals(index, Tree.commit_index(git_dir, head))
end

local function print_nothing_to_commit(git_dir, head)
    print("On branch " .. (Refs.current_branch(git_dir) or "HEAD"))
    if not head or head == "" then
        print("")
        print("Initial commit")
        print("")
        print("nothing to commit (create/copy files and use \"git add\" to track)")
    else
        print("nothing to commit, working tree clean")
    end
end

local function split_diff_lines(text)
    local lines = {}
    local pos = 1
    text = tostring(text or "")
    while pos <= #text do
        local next_newline = text:find("\n", pos, true)
        if next_newline then
            lines[#lines + 1] = text:sub(pos, next_newline)
            pos = next_newline + 1
        else
            lines[#lines + 1] = text:sub(pos)
            break
        end
    end
    return lines
end

local function line_delta(old_content, new_content)
    local old_lines = split_diff_lines(old_content)
    local new_lines = split_diff_lines(new_content)
    local previous = {}
    for j = 0, #new_lines do
        previous[j] = 0
    end
    for i = 1, #old_lines do
        local current = { [0] = 0 }
        for j = 1, #new_lines do
            if old_lines[i] == new_lines[j] then
                current[j] = previous[j - 1] + 1
            else
                current[j] = math.max(previous[j], current[j - 1])
            end
        end
        previous = current
    end
    local common = previous[#new_lines] or 0
    return #new_lines - common, #old_lines - common
end

local function commit_summary(git_dir, old_index, new_index)
    local paths = {}
    local seen = {}
    for path in pairs(old_index or {}) do
        paths[#paths + 1] = path
        seen[path] = true
    end
    for path in pairs(new_index or {}) do
        if not seen[path] then
            paths[#paths + 1] = path
        end
    end
    table.sort(paths)

    local summary = { changed = 0, insertions = 0, deletions = 0, creates = {}, deletes = {} }
    for _, path in ipairs(paths) do
        local old_entry = old_index and old_index[path]
        local new_entry = new_index and new_index[path]
        if not old_entry and new_entry then
            summary.changed = summary.changed + 1
            summary.creates[#summary.creates + 1] = { path = path, mode = new_entry.mode or "100644" }
            local _, content = Objects.read_loose(git_dir, new_entry.oid)
            local added = line_delta("", content)
            summary.insertions = summary.insertions + added
        elseif old_entry and not new_entry then
            summary.changed = summary.changed + 1
            summary.deletes[#summary.deletes + 1] = { path = path, mode = old_entry.mode or "100644" }
            local _, content = Objects.read_loose(git_dir, old_entry.oid)
            local _, removed = line_delta(content, "")
            summary.deletions = summary.deletions + removed
        elseif old_entry and new_entry and (old_entry.oid ~= new_entry.oid or old_entry.mode ~= new_entry.mode) then
            summary.changed = summary.changed + 1
            local _, old_content = Objects.read_loose(git_dir, old_entry.oid)
            local _, new_content = Objects.read_loose(git_dir, new_entry.oid)
            local added, removed = line_delta(old_content, new_content)
            summary.insertions = summary.insertions + added
            summary.deletions = summary.deletions + removed
        end
    end
    return summary
end

local function plural(n, one, many)
    return tostring(n) .. " " .. (n == 1 and one or many)
end

local function print_commit_summary(summary)
    local parts = { plural(summary.changed, "file changed", "files changed") }
    if summary.insertions > 0 then
        parts[#parts + 1] = plural(summary.insertions, "insertion(+)", "insertions(+)")
    end
    if summary.deletions > 0 then
        parts[#parts + 1] = plural(summary.deletions, "deletion(-)", "deletions(-)")
    end
    print(" " .. table.concat(parts, ", "))
    for _, entry in ipairs(summary.deletes) do
        print(" delete mode " .. entry.mode .. " " .. entry.path)
    end
    for _, entry in ipairs(summary.creates) do
        print(" create mode " .. entry.mode .. " " .. entry.path)
    end
end

function Commit.run(message, opts)
    opts = opts or {}
    local repo, git_dir = Path.require_repo(opts.cwd or ".")
    if opts.all then
        local index = Objects.read_index(git_dir)
        Worktree.add_path(repo, git_dir, index, ".")
        Objects.write_index(git_dir, index, repo)
    end
    local index = Objects.read_index(git_dir)
    local parent = Refs.head_oid(git_dir)
    local parents = {}
    if parent and parent ~= "" then
        parents[#parents + 1] = parent
    end
    if not opts.allow_empty and no_changes(git_dir, parent, index) then
        print_nothing_to_commit(git_dir, parent)
        return nil, 1
    end
    ConfigStore.require_identity(git_dir)
    local old_index = parent and parent ~= "" and Tree.commit_index(git_dir, parent) or {}
    local summary = commit_summary(git_dir, old_index, index)
    local tree = Tree.from_index(git_dir, index, "")
    local oid = Objects.write_commit(git_dir, tree, parents, message, opts)
    Refs.update_head(git_dir, oid, "commit: " .. message:gsub("\n.*$", ""))
    local root = #parents == 0 and " (root-commit)" or ""
    print("[" .. (Refs.current_branch(git_dir) or "detached HEAD") .. root .. " " .. oid:sub(1, 7) .. "] " .. message:gsub("\n.*$", ""))
    print_commit_summary(summary)
    return oid
end

function Commit.cli(argv, env)
    local parsed = Args.parse(argv, {
        options = {
            m = "value",
            message = "value",
        },
    })
    local message = parsed.options.m or parsed.options.message
    if not message then
        error("commit requires -m <message>")
    end
    local _, code = Commit.run(message, {
        cwd = env.cwd,
        all = parsed.flags.a or parsed.flags.all,
        allow_empty = parsed.flags["allow-empty"],
    })
    return code
end

return Commit
