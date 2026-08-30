local Color = loadModule("lib.color")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Progress = loadModule("lib.progress")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Text = loadModule("lib.text")
local Tree = loadModule("lib.tree")
local WorktreeState = loadModule("lib.worktree_state")

local Diff = {}

local function parse_diff_args(args)
    local opts = {
        name_only = false,
        name_status = false,
        stat = false,
        full_index = false,
        abbrev = 7,
        color = nil,
        cached = false,
        paths = {},
    }
    local path_mode = false
    for _, arg in ipairs(args) do
        if path_mode then
            opts.paths[arg] = true
        elseif arg == "--" then
            path_mode = true
        elseif arg == "--name-only" then
            opts.name_only = true
        elseif arg == "--name-status" then
            opts.name_status = true
        elseif arg == "--stat" then
            opts.stat = true
        elseif arg == "--cached" or arg == "--staged" then
            opts.cached = true
        elseif arg == "--full-index" then
            opts.full_index = true
            opts.abbrev = 40
        elseif arg == "--color" then
            opts.color = "always"
        elseif arg == "--no-color" then
            opts.color = "never"
        else
            local abbrev = arg:match("^%-%-abbrev=(%d+)$")
            if abbrev then
                opts.abbrev = tonumber(abbrev)
            elseif arg:match("^%-%-color=") then
                opts.color = arg:match("=(.+)$")
            elseif arg:sub(1, 1) ~= "-" then
                opts.paths[arg] = true
            end
        end
    end
    return opts
end

local function has_path_filter(paths)
    for _ in pairs(paths) do
        return true
    end
    return false
end

local function range_text(start_line, count)
    if count == 0 then
        return tostring(math.max(start_line - 1, 0)) .. ",0"
    end
    if count == 1 then
        return tostring(start_line)
    end
    return tostring(start_line) .. "," .. tostring(count)
end

local function diff_ops(old_lines, new_lines)
    local ops = {}
    local i, j = 1, 1
    local lookahead = 64
    while i <= #old_lines or j <= #new_lines do
        if i <= #old_lines and j <= #new_lines and old_lines[i] == new_lines[j] then
            ops[#ops + 1] = { op = " ", text = old_lines[i], old = i, new = j }
            i, j = i + 1, j + 1
        elseif i > #old_lines then
            ops[#ops + 1] = { op = "+", text = new_lines[j], old = i, new = j }
            j = j + 1
        elseif j > #new_lines then
            ops[#ops + 1] = { op = "-", text = old_lines[i], old = i, new = j }
            i = i + 1
        else
            local best_a, best_b
            for a = 0, math.min(lookahead, #old_lines - i) do
                for b = 0, math.min(lookahead, #new_lines - j) do
                    if old_lines[i + a] == new_lines[j + b] then
                        if not best_a or a + b < best_a + best_b then
                            best_a, best_b = a, b
                        end
                    end
                end
            end
            if best_a then
                for n = 0, best_a - 1 do
                    ops[#ops + 1] = { op = "-", text = old_lines[i + n], old = i + n, new = j }
                end
                for n = 0, best_b - 1 do
                    ops[#ops + 1] = { op = "+", text = new_lines[j + n], old = i + best_a, new = j + n }
                end
                i, j = i + best_a, j + best_b
            else
                ops[#ops + 1] = { op = "-", text = old_lines[i], old = i, new = j }
                ops[#ops + 1] = { op = "+", text = new_lines[j], old = i + 1, new = j }
                i, j = i + 1, j + 1
            end
        end
    end
    return ops
end

local function print_hunks(old_lines, new_lines, opts)
    local ops = diff_ops(old_lines, new_lines)
    local change_positions = {}
    for i, op in ipairs(ops) do
        if op.op ~= " " then
            change_positions[#change_positions + 1] = i
        end
    end
    local c = 1
    local context = 3
    while c <= #change_positions do
        local first_change = change_positions[c]
        local last_change = first_change
        c = c + 1
        while c <= #change_positions and change_positions[c] <= last_change + context * 2 + 1 do
            last_change = change_positions[c]
            c = c + 1
        end
        local first = math.max(1, first_change - context)
        local last = math.min(#ops, last_change + context)
        local old_start, new_start
        local old_count, new_count = 0, 0
        for i = first, last do
            local op = ops[i]
            if op.op ~= "+" then
                old_start = old_start or op.old
                old_count = old_count + 1
            end
            if op.op ~= "-" then
                new_start = new_start or op.new
                new_count = new_count + 1
            end
            old_start = old_start or op.old
            new_start = new_start or op.new
        end
        Color.print(opts.use_color, "diff_hunk", string.format(
            "@@ -%s +%s @@",
            range_text(old_start or 1, old_count),
            range_text(new_start or 1, new_count)
        ))
        for i = first, last do
            local op = ops[i]
            if op.op == "-" then
                Color.print(opts.use_color, "diff_removed", "-" .. op.text)
            elseif op.op == "+" then
                Color.print(opts.use_color, "diff_added", "+" .. op.text)
            else
                print(" " .. op.text)
            end
        end
    end
end

local function print_file_diff_with_opts(path, old_content, new_content, opts, status, old_mode, new_mode)
    local old_lines = Text.content_lines(old_content)
    local new_lines = Text.content_lines(new_content)
    local old_oid = (status == "A" and Refs.zero_oid() or Objects.object_oid("blob", old_content)):sub(1, opts.abbrev)
    local new_oid = (status == "D" and Refs.zero_oid() or Objects.object_oid("blob", new_content)):sub(1, opts.abbrev)
    Color.print(opts.use_color, "diff_meta", "diff --git a/" .. path .. " b/" .. path)
    if status == "A" then
        Color.print(opts.use_color, "diff_meta", "new file mode " .. (new_mode or "100644"))
        Color.print(opts.use_color, "diff_meta", "index " .. old_oid .. ".." .. new_oid)
        Color.print(opts.use_color, "diff_meta", "--- /dev/null")
        Color.print(opts.use_color, "diff_meta", "+++ b/" .. path)
    elseif status == "D" then
        Color.print(opts.use_color, "diff_meta", "deleted file mode " .. (old_mode or "100644"))
        Color.print(opts.use_color, "diff_meta", "index " .. old_oid .. ".." .. new_oid)
        Color.print(opts.use_color, "diff_meta", "--- a/" .. path)
        Color.print(opts.use_color, "diff_meta", "+++ /dev/null")
    else
        Color.print(opts.use_color, "diff_meta", "index " .. old_oid .. ".." .. new_oid .. " " .. (new_mode or old_mode or "100644"))
        Color.print(opts.use_color, "diff_meta", "--- a/" .. path)
        Color.print(opts.use_color, "diff_meta", "+++ b/" .. path)
    end
    print_hunks(old_lines, new_lines, opts)
end

local function mode6(mode)
    if not mode or mode == "0" or mode == "000000" then
        return "000000"
    end
    if mode == "40000" then
        return "040000"
    end
    return mode
end

local function raw_status(old_entry, new_entry)
    if not old_entry and new_entry then
        return "A"
    end
    if old_entry and not new_entry then
        return "D"
    end
    if old_entry.mode ~= new_entry.mode then
        return "T"
    end
    return "M"
end

local function index_changes(old_index, new_index)
    local paths = {}
    local seen = {}
    for p in pairs(old_index) do
        if not seen[p] then paths[#paths + 1], seen[p] = p, true end
    end
    for p in pairs(new_index) do
        if not seen[p] then paths[#paths + 1], seen[p] = p, true end
    end
    table.sort(paths)
    local changes = {}
    for _, path in ipairs(paths) do
        local old_entry = old_index[path]
        local new_entry = new_index[path]
        if (not old_entry and new_entry)
            or (old_entry and not new_entry)
            or (old_entry and new_entry and (old_entry.oid ~= new_entry.oid or old_entry.mode ~= new_entry.mode)) then
            changes[#changes + 1] = {
                path = path,
                old = old_entry,
                new = new_entry,
                status = raw_status(old_entry, new_entry),
            }
        end
        Progress.maybe(Diff)
    end
    return changes
end

local function print_raw_changes(changes, opts)
    for _, change in ipairs(changes) do
        if opts.name_only then
            print(change.path)
        elseif opts.name_status then
            print(change.status .. "\t" .. change.path)
        else
            local old_entry = change.old or { mode = "000000", oid = Refs.zero_oid() }
            local new_entry = change.new or { mode = "000000", oid = Refs.zero_oid() }
            print(string.format(":%s %s %s %s %s\t%s",
                mode6(old_entry.mode),
                mode6(new_entry.mode),
                old_entry.oid or Refs.zero_oid(),
                new_entry.oid or Refs.zero_oid(),
                change.status,
                change.path))
        end
    end
end

local function worktree_index(repo, git_dir, base_index, zero_changed_oid)
    local out = {}
    local index_modified = WorktreeState.index_modified(git_dir)
    for path, entry in pairs(base_index) do
        local state = WorktreeState.state(repo, path, entry, index_modified)
        if state == "clean" then
            out[path] = { mode = entry.mode, oid = entry.oid, size = entry.size }
        elseif state ~= "deleted" then
            local oid
            if zero_changed_oid and state == "modified" then
                oid = Refs.zero_oid()
            else
                oid = WorktreeState.oid(repo, path)
                if zero_changed_oid and oid ~= entry.oid then
                    oid = Refs.zero_oid()
                end
            end
            out[path] = { mode = entry.mode, oid = oid, size = entry.size }
        end
        Progress.maybe(Diff)
    end
    return out
end

local function commit_tree_oid(git_dir, commit_oid)
    if not commit_oid or commit_oid == "" then
        return nil
    end
    local kind, content = Objects.read_loose(git_dir, commit_oid)
    if kind ~= "commit" then
        error(commit_oid .. " is not a commit")
    end
    return Objects.parse_commit(content).tree
end

local function blob_content(git_dir, entry)
    if not entry then
        return ""
    end
    local kind, content = Objects.read_loose(git_dir, entry.oid)
    if kind ~= "blob" then
        error(entry.oid .. " is not a blob")
    end
    return content
end

local function staged_diff_changes(git_dir, index, opts)
    local tree_oid = commit_tree_oid(git_dir, Refs.head_oid(git_dir))
    local staged = Tree.diff_index_to_tree(git_dir, index, tree_oid)
    local paths = {}
    for path in pairs(staged) do
        paths[#paths + 1] = path
    end
    table.sort(paths)
    local changes = {}
    for _, path in ipairs(paths) do
        if (not has_path_filter(opts.paths)) or opts.paths[path] then
            local old_entry = tree_oid and Tree.lookup(git_dir, tree_oid, path) or nil
            local new_entry = index[path]
            local change = {
                path = path,
                status = staged[path],
                deleted = staged[path] == "D",
                old_entry = old_entry,
                new_entry = new_entry,
            }
            if not opts.name_only and not opts.name_status then
                change.old_content = blob_content(git_dir, old_entry)
                change.new_content = blob_content(git_dir, new_entry)
            end
            changes[#changes + 1] = change
        end
        Progress.maybe(Diff)
    end
    return changes
end

function Diff.run(args, cwd)
    local repo, git_dir = Path.find_repo(cwd)
    if not repo then
        error("warning: Not a git repository. Use --no-index to compare two paths outside a working tree\nusage: git diff --no-index [<options>] <path> <path>", 0)
    end
    local opts = parse_diff_args(args)
    opts.use_color = Color.enabled(git_dir, "diff", opts.color)
    local index = Objects.read_index(git_dir)
    local changed = {}
    if opts.cached then
        changed = staged_diff_changes(git_dir, index, opts)
    else
    local index_modified = WorktreeState.index_modified(git_dir)
    local paths = {}
    for p in pairs(index) do
        paths[#paths + 1] = p
    end
    table.sort(paths)
    for _, p in ipairs(paths) do
        if (not has_path_filter(opts.paths)) or opts.paths[p] then
            local entry = index[p]
            local state = WorktreeState.state(repo, p, entry, index_modified)
            local changed_path = state == "modified" or state == "deleted"
            local new_content
            if state == "check" then
                new_content = WorktreeState.content(repo, p)
                changed_path = Objects.object_oid("blob", new_content) ~= entry.oid
            end
            if changed_path then
                local change = {
                    path = p,
                    deleted = state == "deleted",
                    status = state == "deleted" and "D" or "M",
                    old_entry = entry,
                    new_entry = state == "deleted" and nil or entry,
                }
                if not opts.name_only and not opts.name_status then
                    local old_kind, old_content = Objects.read_loose(git_dir, entry.oid)
                    if old_kind ~= "blob" then
                        error(entry.oid .. " is not a blob")
                    end
                    change.old_content = old_content
                    change.new_content = state == "deleted" and "" or (new_content or WorktreeState.content(repo, p))
                end
                changed[#changed + 1] = change
            end
        end
    end
    end
    if opts.name_only then
        for _, change in ipairs(changed) do
            print(change.path)
        end
        return
    end
    if opts.name_status then
        for _, change in ipairs(changed) do
            print((change.status or (change.deleted and "D" or "M")) .. "\t" .. change.path)
        end
        return
    end
    if opts.stat then
        local files, insertions, deletions = 0, 0, 0
        local width = 0
        for _, change in ipairs(changed) do
            width = math.max(width, #change.path)
        end
        for _, change in ipairs(changed) do
            local old_count = #Text.content_lines(change.old_content)
            local new_count = #Text.content_lines(change.new_content)
            local plus = change.status == "D" and 0 or math.max(new_count, 0)
            local minus = change.status == "A" and 0 or math.max(old_count, 0)
            print(string.format(" %-" .. tostring(width) .. "s | %d %s%s", change.path, plus + minus, string.rep("+", plus), string.rep("-", minus)))
            files = files + 1
            insertions = insertions + plus
            deletions = deletions + minus
        end
        if files > 0 then
            local file_word = files == 1 and "file changed" or "files changed"
            local insertion_word = insertions == 1 and "insertion(+)" or "insertions(+)"
            local deletion_word = deletions == 1 and "deletion(-)" or "deletions(-)"
            print(string.format(" %d %s, %d %s, %d %s", files, file_word, insertions, insertion_word, deletions, deletion_word))
        end
        return
    end
    for _, change in ipairs(changed) do
        print_file_diff_with_opts(
            change.path,
            change.old_content,
            change.new_content,
            opts,
            change.status,
            change.old_entry and change.old_entry.mode,
            change.new_entry and change.new_entry.mode
        )
    end
end

local function parse_raw_diff_args(args)
    local opts = {
        name_only = false,
        name_status = false,
        no_commit_id = false,
        cached = false,
        revs = {},
    }
    for _, arg in ipairs(args) do
        if arg == "--name-only" then
            opts.name_only = true
        elseif arg == "--name-status" then
            opts.name_status = true
        elseif arg == "--no-commit-id" then
            opts.no_commit_id = true
        elseif arg == "--cached" or arg == "--staged" then
            opts.cached = true
        elseif arg == "-r" or arg == "--raw" then
        elseif arg == "--exit-code" or arg == "--quiet" then
            error("unsupported diff option: " .. arg)
        elseif arg:sub(1, 1) ~= "-" then
            opts.revs[#opts.revs + 1] = arg
        end
    end
    return opts
end

function Diff.tree(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local opts = parse_raw_diff_args(args)
    if #opts.revs == 0 then
        error("usage: git diff-tree <tree-ish> [<tree-ish>]")
    end
    local old_index
    local new_index
    if #opts.revs == 1 then
        local commit_oid = Revision.resolve_commit(git_dir, opts.revs[1])
        local kind, content = Objects.read_loose(git_dir, commit_oid)
        if kind == "commit" then
            local commit = Objects.parse_commit(content)
            if not opts.no_commit_id then
                print(commit_oid)
            end
            old_index = commit.parents[1] and Tree.commit_index(git_dir, commit.parents[1]) or {}
            new_index = Tree.to_index(git_dir, commit.tree, "", {})
        elseif kind == "tree" then
            old_index = {}
            new_index = Tree.to_index(git_dir, commit_oid, "", {})
        else
            error(opts.revs[1] .. " is not a tree")
        end
    else
        old_index = Tree.to_index(git_dir, Revision.resolve_tree(git_dir, opts.revs[1]), "", {})
        new_index = Tree.to_index(git_dir, Revision.resolve_tree(git_dir, opts.revs[2]), "", {})
    end
    print_raw_changes(index_changes(old_index, new_index), opts)
end

function Diff.index(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_raw_diff_args(args)
    local rev = opts.revs[1] or "HEAD"
    local old_index = Tree.to_index(git_dir, Revision.resolve_tree(git_dir, rev), "", {})
    local index = Objects.read_index(git_dir)
    local new_index = opts.cached and index or worktree_index(repo, git_dir, index, true)
    if not opts.cached then
        for path, entry in pairs(index) do
            if not old_index[path] then
                new_index[path] = { mode = entry.mode, oid = entry.oid }
            end
        end
    end
    print_raw_changes(index_changes(old_index, new_index), opts)
end

function Diff.files(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_raw_diff_args(args)
    local index = Objects.read_index(git_dir)
    local wt = worktree_index(repo, git_dir, index, true)
    print_raw_changes(index_changes(index, wt), opts)
end

function Diff.cli(argv, env)
    Diff.run(argv, env.cwd)
end

function Diff.tree_cli(argv, env)
    Diff.tree(argv, env.cwd)
end

function Diff.index_cli(argv, env)
    Diff.index(argv, env.cwd)
end

function Diff.files_cli(argv, env)
    Diff.files(argv, env.cwd)
end

Diff.index_changes = index_changes
Diff.mode6 = mode6
Diff.worktree_index = worktree_index

return Diff
