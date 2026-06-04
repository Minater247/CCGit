local Color = loadModule("lib.color")
local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Progress = loadModule("lib.progress")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Text = loadModule("lib.text")
local Tree = loadModule("lib.tree")

local Diff = {}

local function parse_diff_args(args)
    local opts = {
        name_only = false,
        name_status = false,
        stat = false,
        full_index = false,
        abbrev = 7,
        color = nil,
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

local function print_file_diff_with_opts(path, old_content, new_content, opts)
    local old_lines = Text.content_lines(old_content)
    local new_lines = Text.content_lines(new_content)
    local old_oid = Objects.object_oid("blob", old_content):sub(1, opts.abbrev)
    local new_oid = Objects.object_oid("blob", new_content):sub(1, opts.abbrev)
    Color.print(opts.use_color, "diff_meta", "diff --git a/" .. path .. " b/" .. path)
    Color.print(opts.use_color, "diff_meta", "index " .. old_oid .. ".." .. new_oid .. " 100644")
    Color.print(opts.use_color, "diff_meta", "--- a/" .. path)
    Color.print(opts.use_color, "diff_meta", "+++ b/" .. path)
    local old_range = #old_lines == 1 and "1" or ("1," .. tostring(#old_lines))
    local new_range = #new_lines == 1 and "1" or ("1," .. tostring(#new_lines))
    Color.print(opts.use_color, "diff_hunk", string.format("@@ -%s +%s @@", old_range, new_range))
    for _, line in ipairs(old_lines) do
        Color.print(opts.use_color, "diff_removed", "-" .. line)
    end
    for _, line in ipairs(new_lines) do
        Color.print(opts.use_color, "diff_added", "+" .. line)
    end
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
    for path, entry in pairs(base_index) do
        local full = FS.path_join(repo, path)
        if FS.exists(full) and not FS.isDir(full) then
            local content = FS.read_file(full)
            local oid = Objects.object_oid("blob", content)
            if zero_changed_oid and oid ~= entry.oid then
                oid = Refs.zero_oid()
            end
            out[path] = { mode = entry.mode, oid = oid, size = #content }
        end
        Progress.maybe(Diff)
    end
    return out
end

function Diff.run(args, cwd)
    local repo, git_dir = Path.find_repo(cwd)
    if not repo then
        error("warning: Not a git repository. Use --no-index to compare two paths outside a working tree\nusage: git diff --no-index [<options>] <path> <path>", 0)
    end
    local opts = parse_diff_args(args)
    opts.use_color = Color.enabled(git_dir, "diff", opts.color)
    local index = Objects.read_index(git_dir)
    local paths = {}
    for p in pairs(index) do
        paths[#paths + 1] = p
    end
    table.sort(paths)
    local changed = {}
    for _, p in ipairs(paths) do
        if (not has_path_filter(opts.paths)) or opts.paths[p] then
            local entry = index[p]
            local old_kind, old_content = Objects.read_loose(git_dir, entry.oid)
            if old_kind ~= "blob" then
                error(entry.oid .. " is not a blob")
            end
            local full = FS.path_join(repo, p)
            local new_content = FS.exists(full) and FS.read_file(full) or ""
            local new_oid = Objects.object_oid("blob", new_content)
            if new_oid ~= entry.oid then
                changed[#changed + 1] = { path = p, old_content = old_content, new_content = new_content }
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
            print("M\t" .. change.path)
        end
        return
    end
    if opts.stat then
        local files, insertions, deletions = 0, 0, 0
        for _, change in ipairs(changed) do
            local old_count = #Text.content_lines(change.old_content)
            local new_count = #Text.content_lines(change.new_content)
            local plus = math.max(new_count, 0)
            local minus = math.max(old_count, 0)
            print(string.format(" %s | %d %s%s", change.path, plus + minus, string.rep("+", plus), string.rep("-", minus)))
            files = files + 1
            insertions = insertions + plus
            deletions = deletions + minus
        end
        if files > 0 then
            print(string.format(" %d file changed, %d insertion(+), %d deletion(-)", files, insertions, deletions))
        end
        return
    end
    for _, change in ipairs(changed) do
        print_file_diff_with_opts(change.path, change.old_content, change.new_content, opts)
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
        local commit_oid = Revision.resolve(git_dir, opts.revs[1])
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
