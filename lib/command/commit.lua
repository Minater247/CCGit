local Args = loadModule("lib.args")
local ConfigStore = loadModule("lib.config_store")
local Date = loadModule("lib.date")
local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")
local Util = loadModule("lib.util")
local Worktree = loadModule("lib.worktree")

local Commit = {}

local function print_nothing_to_commit(cwd)
    loadModule("lib.command.status").run(cwd, {}, { initial_commit_wording = true })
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

local function commit_summary(git_dir, old_tree, new_index, staged)
    local paths = {}
    for path in pairs(staged) do
        paths[#paths + 1] = path
    end
    table.sort(paths)

    local summary = { changed = 0, insertions = 0, deletions = 0, creates = {}, deletes = {} }
    for _, path in ipairs(paths) do
        local old_entry = old_tree and Tree.lookup(git_dir, old_tree, path) or nil
        local new_entry = new_index[path]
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

local function head_commit(git_dir)
    local head = Refs.head_oid(git_dir)
    if not head or head == "" then
        return nil
    end
    local kind, content = Objects.read_loose(git_dir, head)
    if kind ~= "commit" then
        error(head .. " is not a commit", 0)
    end
    return head, Objects.parse_commit(content), content
end

local function trailer(git_dir)
    local identity = ConfigStore.require_identity(git_dir)
    return "Signed-off-by: " .. identity.name .. " <" .. identity.email .. ">"
end

local function cleanup_message(message, mode)
    if mode == "verbatim" then
        return message
    end
    local lines = {}
    for _, line in ipairs(Util.split_lines(message)) do
        if not (mode ~= "whitespace" and line:match("^#")) then
            lines[#lines + 1] = (line:gsub("%s+$", ""))
        end
    end
    while #lines > 0 and lines[#lines] == "" do
        table.remove(lines)
    end
    while #lines > 0 and lines[1] == "" do
        table.remove(lines, 1)
    end
    return table.concat(lines, "\n")
end

function Commit.run(message, opts)
    local repo, git_dir = Path.require_repo(opts.cwd)
    if opts.all then
        local index = Objects.read_index(git_dir)
        Worktree.add_path(repo, git_dir, index, ".", nil, { update_only = true })
        Objects.write_index(git_dir, index, repo)
    end
    local index = Objects.read_index(git_dir)
    local unmerged = Objects.unmerged_paths(index)
    if #unmerged > 0 then
        local lines = { "error: Committing is not possible because you have unmerged files." }
        for _, path in ipairs(unmerged) do
            lines[#lines + 1] = "\t" .. path
        end
        lines[#lines + 1] = "hint: Fix them up in the work tree, and then use 'git add/rm <file>'"
        lines[#lines + 1] = "hint: as appropriate to mark resolution and make a commit."
        lines[#lines + 1] = "fatal: Exiting because of an unresolved conflict."
        error(table.concat(lines, "\n"), 0)
    end
    local head, head_commit_data = head_commit(git_dir)
    local parents = {}
    local parent = head
    if opts.amend then
        if not head then
            error("fatal: You have nothing to amend.", 0)
        end
        for _, grandparent in ipairs(head_commit_data.parents) do
            parents[#parents + 1] = grandparent
        end
        parent = head_commit_data.parents[1]
        message = message or head_commit_data.message
        if not opts.author then
            opts.author = head_commit_data.author
            opts.author_date_given = true
        end
    elseif head then
        parents[1] = head
    end
    if message == nil then
        error("fatal: no commit message given", 0)
    end
    message = cleanup_message(message, opts.cleanup)
    if opts.signoff then
        message = message .. "\n\n" .. trailer(git_dir)
    end
    if message == "" and not opts.allow_empty_message then
        error("Aborting commit due to empty commit message.", 0)
    end

    local commit_index = index
    if opts.paths and #opts.paths > 0 then
        commit_index = parent and Tree.commit_index(git_dir, parent) or {}
        for _, path in ipairs(opts.paths) do
            local rel = Path.relpath(repo, Path.resolve_from(opts.cwd, path))
            Worktree.add_path(repo, git_dir, index, rel)
            local prefix = rel == "." and "" or (rel .. "/")
            for entry_path in pairs(commit_index) do
                if entry_path == rel or (prefix ~= "" and entry_path:sub(1, #prefix) == prefix) then
                    commit_index[entry_path] = nil
                end
            end
            for entry_path, entry in pairs(index) do
                if entry_path == rel or (prefix ~= "" and entry_path:sub(1, #prefix) == prefix) then
                    commit_index[entry_path] = entry
                end
            end
        end
        Objects.write_index(git_dir, index, repo)
    end

    local parent_tree = commit_tree_oid(git_dir, parent)
    local staged, root_tree = Tree.diff_index_to_tree(git_dir, commit_index, parent_tree)
    if not opts.allow_empty and not opts.amend and next(staged) == nil then
        print_nothing_to_commit(opts.cwd)
        return nil, 1
    end
    ConfigStore.require_identity(git_dir)
    local summary = commit_summary(git_dir, parent_tree, commit_index, staged)
    Tree.write_index_tree(git_dir, commit_index)
    local oid = Objects.write_commit(git_dir, root_tree, parents, message, opts)
    local subject = message:gsub("\n.*$", "")
    local kind = "commit: "
    if opts.amend then
        kind = "commit (amend): "
    elseif #parents == 0 then
        kind = "commit (initial): "
    end
    Refs.update_head(git_dir, oid, (kind .. subject):gsub("%s+$", ""))
    if not opts.quiet then
        local root = (#parents == 0 and not opts.amend) and " (root-commit)" or ""
        print("[" .. (Refs.current_branch(git_dir) or "detached HEAD") .. root .. " " .. oid:sub(1, 7) .. "] " .. subject)
        local _, written = Objects.read_loose(git_dir, oid)
        local commit = Objects.parse_commit(written)
        local author_name = (commit.author or ""):match("^(.-) %d+ [%+%-]%d%d%d%d$")
        local committer_name = (commit.committer or ""):match("^(.-) %d+ [%+%-]%d%d%d%d$")
        if author_name and author_name ~= committer_name then
            print(" Author: " .. author_name)
        end
        local author_time, author_zone = (commit.author or ""):match("(%d+) ([%+%-]%d%d%d%d)$")
        if author_time and opts.author_date_given then
            print(" Date: " .. Date.format_ident(tonumber(author_time), author_zone))
        end
        if summary.changed > 0 then
            print_commit_summary(summary)
        end
    end
    return oid
end

local function read_message_file(path, cwd)
    if path == "-" then
        return io.read("*a") or ""
    end
    local full = Path.resolve_from(cwd, path)
    if not FS.exists(full) then
        error("fatal: could not read log file '" .. path .. "': No such file or directory", 0)
    end
    return FS.read_file(full)
end

local function subject_of(git_dir, rev)
    local oid = Revision.resolve_commit(git_dir, rev)
    local _, content = Objects.read_loose(git_dir, oid)
    return (Objects.parse_commit(content).message:gsub("\n.*$", ""))
end

local function author_ident(value, date)
    local name, email = value:match("^%s*(.-)%s*<([^>]*)>")
    if not name then
        error("fatal: malformed --author parameter", 0)
    end
    return name .. " <" .. email .. "> " .. tostring(Util.unix_time(date)) .. " +0000"
end

function Commit.cli(argv, env)
    local parsed = Args.parse(argv, {
        options = {
            m = "value",
            message = "value",
            F = "value",
            file = "value",
            C = "value",
            c = "value",
            ["reuse-message"] = "value",
            author = "value",
            date = "value",
            cleanup = "value",
            fixup = "value",
            squash = "value",
        },
    })
    local _, git_dir = Path.require_repo(env.cwd)
    local messages = {}
    local index = 1
    while index <= #argv do
        local arg = argv[index]
        local inline = arg:match("^%-%-message=(.*)$") or arg:match("^%-m(.+)$")
        if inline then
            messages[#messages + 1] = inline
        elseif arg == "-m" or arg == "--message" then
            index = index + 1
            messages[#messages + 1] = argv[index] or ""
        elseif arg == "--" then
            break
        end
        index = index + 1
    end
    local message = #messages > 0 and table.concat(messages, "\n\n") or nil
    local source = parsed.options.F or parsed.options.file
    if source then
        message = read_message_file(source, env.cwd)
    end
    local reuse = parsed.options.C or parsed.options.c or parsed.options["reuse-message"]
    if reuse then
        local oid = Revision.resolve_commit(git_dir, reuse)
        local _, content = Objects.read_loose(git_dir, oid)
        message = Objects.parse_commit(content).message
    end
    if parsed.options.fixup then
        message = "fixup! " .. subject_of(git_dir, parsed.options.fixup)
    elseif parsed.options.squash then
        message = "squash! " .. subject_of(git_dir, parsed.options.squash)
    end
    local amend = parsed.flags.amend
    if not message and not amend then
        error("commit requires -m <message>", 0)
    end
    local date = parsed.options.date
    local _, code = Commit.run(message, {
        cwd = env.cwd,
        all = parsed.flags.a or parsed.flags.all,
        allow_empty = parsed.flags["allow-empty"],
        allow_empty_message = parsed.flags["allow-empty-message"],
        amend = amend,
        quiet = parsed.flags.q or parsed.flags.quiet,
        signoff = parsed.flags.s or parsed.flags.signoff,
        cleanup = parsed.options.cleanup,
        author = parsed.options.author and author_ident(parsed.options.author, date) or nil,
        author_date_given = date ~= nil,
        time = date and Date.parse(date) or nil,
        paths = parsed.values,
    })
    return code
end

return Commit
