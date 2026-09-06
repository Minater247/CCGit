local Args = loadModule("lib.args")
local Color = loadModule("lib.color")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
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
        branch = parsed.flags.b or parsed.flags.branch or false,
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

local function mark_reachable(git_dir, oid, out)
    if not oid or oid == "" or out[oid] then
        return
    end
    out[oid] = true
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind == "commit" then
        for _, parent in ipairs(Objects.parse_commit(content).parents) do
            mark_reachable(git_dir, parent, out)
        end
    end
end

local function count_reachable_not_in(git_dir, oid, excluded)
    local seen = {}
    local count = 0
    local function walk(current)
        if not current or current == "" or seen[current] or excluded[current] then
            return
        end
        seen[current] = true
        count = count + 1
        local kind, content = Objects.read_loose(git_dir, current)
        if kind == "commit" then
            for _, parent in ipairs(Objects.parse_commit(content).parents) do
                walk(parent)
            end
        end
    end
    walk(oid)
    return count
end

local function upstream_for(git_dir, branch)
    local ref, name = Revision.upstream_ref(git_dir, branch)
    if not ref then
        return nil
    end
    return name, ref
end

local function branch_header(git_dir, branch, head)
    if not branch then
        return "## HEAD (no branch)"
    end
    local upstream_name, upstream_ref = upstream_for(git_dir, branch)
    if not upstream_name then
        return "## " .. branch
    end
    local upstream_oid = Refs.read(git_dir, upstream_ref)
    if not upstream_oid then
        return "## " .. branch .. "..." .. upstream_name .. " [gone]"
    end
    local upstream_reachable = {}
    local head_reachable = {}
    mark_reachable(git_dir, upstream_oid, upstream_reachable)
    mark_reachable(git_dir, head, head_reachable)
    local ahead = count_reachable_not_in(git_dir, head, upstream_reachable)
    local behind = count_reachable_not_in(git_dir, upstream_oid, head_reachable)
    local suffix = ""
    if ahead > 0 and behind > 0 then
        suffix = " [ahead " .. ahead .. ", behind " .. behind .. "]"
    elseif ahead > 0 then
        suffix = " [ahead " .. ahead .. "]"
    elseif behind > 0 then
        suffix = " [behind " .. behind .. "]"
    end
    return "## " .. branch .. "..." .. upstream_name .. suffix
end

local function upstream_lines(git_dir, branch, head)
    if not branch then
        return {}
    end
    local upstream_name, upstream_ref = upstream_for(git_dir, branch)
    if not upstream_name then
        return {}
    end
    local upstream_oid = Refs.read(git_dir, upstream_ref)
    if not upstream_oid then
        return {
            "Your branch is based on '" .. upstream_name .. "', but the upstream is gone.",
            "  (use \"git branch --unset-upstream\" to fixup)",
        }
    end
    local upstream_reachable = {}
    local head_reachable = {}
    mark_reachable(git_dir, upstream_oid, upstream_reachable)
    mark_reachable(git_dir, head, head_reachable)
    local ahead = count_reachable_not_in(git_dir, head, upstream_reachable)
    local behind = count_reachable_not_in(git_dir, upstream_oid, head_reachable)
    local function commits(n)
        return n == 1 and "1 commit" or (tostring(n) .. " commits")
    end
    if ahead > 0 and behind > 0 then
        return {
            "Your branch and '" .. upstream_name .. "' have diverged,",
            "and have " .. tostring(ahead) .. " and " .. tostring(behind) .. " different commits each, respectively.",
            "  (use \"git pull\" if you want to integrate the remote branch with yours)",
        }
    elseif ahead > 0 then
        return {
            "Your branch is ahead of '" .. upstream_name .. "' by " .. commits(ahead) .. ".",
            "  (use \"git push\" to publish your local commits)",
        }
    elseif behind > 0 then
        return {
            "Your branch is behind '" .. upstream_name .. "' by " .. commits(behind)
                .. ", and can be fast-forwarded.",
            "  (use \"git pull\" to update your local branch)",
        }
    end
    return { "Your branch is up to date with '" .. upstream_name .. "'." }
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

function Status.run(cwd, args, overrides)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_status_args(args or {})
    for key, value in pairs(overrides or {}) do
        opts[key] = value
    end
    local use_color = Color.enabled(git_dir, "status")
    local full_index = Objects.read_index(git_dir)
    local unmerged_paths = Objects.unmerged_paths(full_index)
    local unmerged_codes = {}
    do
        local sides = {}
        for _, entry in pairs(full_index) do
            local stage = entry.stage or 0
            if stage > 0 and entry.path then
                sides[entry.path] = sides[entry.path] or {}
                sides[entry.path][stage] = true
            end
        end
        for path, present in pairs(sides) do
            local code
            if present[1] and present[2] and present[3] then
                code = "UU"
            elseif present[1] and present[2] then
                code = "UD"
            elseif present[1] and present[3] then
                code = "DU"
            elseif present[2] and present[3] then
                code = "AA"
            elseif present[2] then
                code = "AU"
            elseif present[3] then
                code = "UA"
            else
                code = "DD"
            end
            unmerged_codes[path] = code
        end
    end
    local index = {}
    for key, entry in pairs(full_index) do
        if (entry.stage or 0) == 0 then
            index[key] = entry
        end
    end
    local index_modified = WorktreeState.index_modified(git_dir)
    local head = Refs.head_oid(git_dir)
    local has_commits = head ~= nil and head ~= ""
    local tree_oid = status_tree_oid(git_dir, head)
    local staged = Tree.diff_index_to_tree(git_dir, index, tree_oid)
    local files = {}
    Worktree.list_files(repo, "", files, nil, { git_dir = git_dir, index = index })
    local unstaged, seen, untracked = {}, {}, {}
    local refresh_index = false
    for _, p in ipairs(files) do
        seen[p] = true
        local e = index[p]
        if not e then
            untracked[#untracked + 1] = p
        else
            local state = WorktreeState.state(repo, p, e, index_modified)
            if state == "modified" then
                unstaged[p] = "M"
            elseif state == "submodule-modified" then
                unstaged[p] = "m"
            elseif state == "submodule-untracked" then
                unstaged[p] = "?"
            elseif state == "check" then
                if e.oid ~= WorktreeState.oid(repo, p) then
                    unstaged[p] = "M"
                else
                    e._refresh_stat = true
                    refresh_index = true
                end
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

    if refresh_index then
        Objects.write_index(git_dir, index, repo)
    end

    if opts.short then
        if opts.branch then
            print(branch_header(git_dir, Refs.current_branch(git_dir), head))
        end
        local paths = {}
        for p in pairs(staged) do paths[p] = true end
        for p in pairs(unstaged) do paths[p] = true end
        for p in pairs(unmerged_codes) do paths[p] = true end
        for _, p in ipairs(sorted_keys(paths)) do
            if unmerged_codes[p] then
                Color.print(use_color, "unstaged", unmerged_codes[p] .. " " .. p)
            else
                Color.print(use_color, unstaged[p] and "unstaged" or "staged", (staged[p] or " ") .. (unstaged[p] or " ") .. " " .. p)
            end
        end
        for _, p in ipairs(untracked) do
            Color.print(use_color, "untracked", "?? " .. p)
        end
        return
    end

    local branch = Refs.current_branch(git_dir) or "detached HEAD"
    local staged_paths = sorted_keys(staged)
    local unstaged_paths = sorted_keys(unstaged)
    local has_changes = #staged_paths > 0 or #unstaged_paths > 0 or #untracked > 0 or #unmerged_paths > 0

    print("On branch " .. branch)
    if not has_commits then
        print("")
        print(opts.initial_commit_wording and "Initial commit" or "No commits yet")
    end
    local tracking = upstream_lines(git_dir, Refs.current_branch(git_dir), head)
    for _, line in ipairs(tracking) do
        print(line)
    end
    if not has_changes then
        if not has_commits then
            print("")
            print("nothing to commit (create/copy files and use \"git add\" to track)")
        else
            if #tracking > 0 then
                print("")
            end
            print("nothing to commit, working tree clean")
        end
        return
    end
    if #tracking > 0 then
        print("")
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
