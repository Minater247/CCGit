local Args = loadModule("lib.args")
local Color = loadModule("lib.color")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")
local Worktree = loadModule("lib.worktree")
local WorktreeState = loadModule("lib.worktree_state")

local Status = {}

local function parse_status_args(args)
    local parsed = Args.parse(args, {
        options = {
            porcelain = "optional",
            u = "optional",
            ["untracked-files"] = "optional",
        },
    })
    local opts = {
        short = parsed.flags.s or parsed.flags.short or false,
        porcelain = parsed.flags.porcelain or parsed.options.porcelain ~= nil or false,
        untracked = "normal",
    }
    if opts.porcelain then
        opts.short = true
    end
    local untracked = parsed.options.u or parsed.options["untracked-files"]
    if parsed.flags.u or parsed.flags["untracked-files"] then
        untracked = "all"
    end
    if untracked == "no" or untracked == "all" or untracked == "normal" then
        opts.untracked = untracked
    end
    return opts
end

local function change_label(code)
    if code == "A" then
        return "new file:   "
    elseif code == "D" then
        return "deleted:    "
    end
    return "modified:   "
end

local function sorted_keys(map)
    local out = {}
    for path in pairs(map) do
        out[#out + 1] = path
    end
    table.sort(out)
    return out
end

local function tracked_under(index, rel)
    local prefix = rel == "" and "" or (rel .. "/")
    for path in pairs(index) do
        if path == rel or path:sub(1, #prefix) == prefix then
            return true
        end
    end
    return false
end

local function normal_untracked(paths, index, git_dir, tree_oid)
    local out = {}
    local seen = {}
    for _, path in ipairs(paths) do
        local collapsed = path
        local current = ""
        for part in path:gmatch("[^/]+") do
            current = current == "" and part or (current .. "/" .. part)
            if current ~= path and not tracked_under(index, current) and not Tree.has_path_under(git_dir, tree_oid, current) then
                collapsed = current .. "/"
                break
            end
        end
        if not seen[collapsed] then
            out[#out + 1] = collapsed
            seen[collapsed] = true
        end
    end
    table.sort(out)
    return out
end

local function head_tree(git_dir, head)
    local kind, content = Objects.read_loose(git_dir, head)
    if kind ~= "commit" then
        error(head .. " is not a commit")
    end
    return Objects.parse_commit(content).tree
end

local function status_tree_oid(git_dir, head)
    if not head or head == "" then
        return nil
    end
    return head_tree(git_dir, head)
end

function Status.run(cwd, args)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_status_args(args or {})
    local use_color = Color.enabled(git_dir, "status")
    local index = Objects.read_index(git_dir)
    local index_modified = WorktreeState.index_modified(git_dir)
    local head = Refs.head_oid(git_dir)
    local has_commits = head ~= nil and head ~= ""
    local tree_oid = status_tree_oid(git_dir, head)
    local staged = Tree.diff_index_to_tree(git_dir, index, tree_oid)
    local files = {}
    Worktree.list_files(repo, "", files, nil, { git_dir = git_dir, index = index })
    local unstaged, seen, untracked = {}, {}, {}
    for _, p in ipairs(files) do
        seen[p] = true
        local e = index[p]
        if not e then
            untracked[#untracked + 1] = p
        else
            local state = WorktreeState.state(repo, p, e, index_modified)
            if state == "modified" then
                unstaged[p] = "M"
            elseif state == "check" and e.oid ~= WorktreeState.oid(repo, p) then
                unstaged[p] = "M"
            end
        end
    end
    for p in pairs(index) do
        if not seen[p] then
            unstaged[p] = "D"
        end
    end
    table.sort(untracked)

    if opts.untracked == "no" then
        untracked = {}
    elseif opts.untracked == "normal" then
        untracked = normal_untracked(untracked, index, git_dir, tree_oid)
    end

    if opts.short then
        local paths = {}
        for p in pairs(staged) do paths[p] = true end
        for p in pairs(unstaged) do paths[p] = true end
        for _, p in ipairs(sorted_keys(paths)) do
            Color.print(use_color, unstaged[p] and "unstaged" or "staged", (staged[p] or " ") .. (unstaged[p] or " ") .. " " .. p)
        end
        for _, p in ipairs(untracked) do
            Color.print(use_color, "untracked", "?? " .. p)
        end
        return
    end

    local branch = Refs.current_branch(git_dir) or "detached HEAD"
    local staged_paths = sorted_keys(staged)
    local unstaged_paths = sorted_keys(unstaged)
    local has_changes = #staged_paths > 0 or #unstaged_paths > 0 or #untracked > 0

    print("On branch " .. branch)
    if not has_commits then
        print("")
        print("No commits yet")
    end
    if not has_changes then
        if not has_commits then
            print("")
            print("nothing to commit (create/copy files and use \"git add\" to track)")
        else
            print("nothing to commit, working tree clean")
        end
        return
    end

    local printed_section = false
    if #staged_paths > 0 then
        if not has_commits then
            print("")
        end
        Color.print(use_color, "staged", "Changes to be committed:")
        Color.print(use_color, "help", "  (use \"git restore --staged <file>...\" to unstage)")
        for _, p in ipairs(staged_paths) do
            Color.print(use_color, "staged", "\t" .. change_label(staged[p]) .. p)
        end
        printed_section = true
    end
    if #unstaged_paths > 0 then
        if not has_commits then
            print("")
        elseif printed_section then
            print("")
        end
        Color.print(use_color, "unstaged", "Changes not staged for commit:")
        local has_deleted = false
        for _, p in ipairs(unstaged_paths) do
            has_deleted = has_deleted or unstaged[p] == "D"
        end
        if has_deleted then
            Color.print(use_color, "help", "  (use \"git add/rm <file>...\" to update what will be committed)")
        else
            Color.print(use_color, "help", "  (use \"git add <file>...\" to update what will be committed)")
        end
        Color.print(use_color, "help", "  (use \"git restore <file>...\" to discard changes in working directory)")
        for _, p in ipairs(unstaged_paths) do
            Color.print(use_color, "unstaged", "\t" .. change_label(unstaged[p]) .. p)
        end
        printed_section = true
    end
    if #untracked > 0 then
        if printed_section or not has_commits then
            print("")
        end
        Color.print(use_color, "untracked", "Untracked files:")
        Color.print(use_color, "help", "  (use \"git add <file>...\" to include in what will be committed)")
        for _, p in ipairs(untracked) do
            Color.print(use_color, "untracked", "\t" .. p)
        end
        printed_section = true
    end
    if #staged_paths == 0 then
        print("")
        if #unstaged_paths > 0 then
            print("no changes added to commit (use \"git add\" and/or \"git commit -a\")")
        else
            print("nothing added to commit but untracked files present (use \"git add\" to track)")
        end
    end
end

function Status.cli(argv, env)
    return Status.run(env.cwd, argv)
end

return Status
