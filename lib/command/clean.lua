local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Pathspec = loadModule("lib.pathspec")
local Pattern = loadModule("lib.pattern")
local Worktree = loadModule("lib.worktree")

local Clean = {}

local function tracked_under(index, rel)
    local prefix = rel == "" and "" or (rel .. "/")
    for path in pairs(index) do
        if path == rel or path:sub(1, #prefix) == prefix then
            return true
        end
    end
    return false
end

local function is_repository(path)
    return FS.exists(FS.path_join(path, ".git"))
end

local function holds_repository(path)
    if is_repository(path) then
        return true
    end
    for _, name in ipairs(FS.list(path)) do
        local child = FS.path_join(path, name)
        if FS.isDir(child) and holds_repository(child) then
            return true
        end
    end
    return false
end

local function excluded(opts, path)
    local decision
    for _, pattern in ipairs(opts.excludes) do
        local negated = pattern:sub(1, 1) == "!"
        local bare = negated and pattern:sub(2) or pattern
        if bare ~= "" and Pattern.matches_path(bare, path) then
            decision = not negated
        end
    end
    return decision
end

local function path_ignored(repo, git_dir, opts, path)
    local decision = excluded(opts, path)
    if decision ~= nil then
        return decision
    end
    if opts.no_standard_ignores then
        return false
    end
    return Worktree.ignore_match(repo, git_dir, path)
end

local function wanted_state(opts, ignored)
    if opts.only_ignored then
        return ignored
    end
    return not ignored
end

local function dir_removable(repo, git_dir, index, rel, opts)
    local entries = FS.list(FS.path_join(repo, rel))
    local count = 0
    for _, name in ipairs(entries) do
        if name ~= ".git" then
            count = count + 1
            local child = rel .. "/" .. name
            local full = FS.path_join(repo, child)
            if index[child] or tracked_under(index, child) then
                return false
            end
            if FS.isDir(full) then
                if is_repository(full) or not dir_removable(repo, git_dir, index, child, opts) then
                    return false
                end
            elseif not wanted_state(opts, path_ignored(repo, git_dir, opts, child)) then
                return false
            end
        end
    end
    if count == 0 then
        return wanted_state(opts, path_ignored(repo, git_dir, opts, rel))
    end
    return true
end

local function collect_untracked(repo, git_dir, index, rel, opts, out, skipped)
    local dir = FS.path_join(repo, rel)
    for _, name in ipairs(FS.list(dir)) do
        local at_root = rel == ""
        local skip_special = name == ".git"
            or (at_root and name == "rom" and Worktree.is_filesystem_root(repo))
        if not skip_special then
            local path = rel == "" and name or (rel .. "/" .. name)
            local full = FS.path_join(repo, path)
            if index[path] then
                local _ = path
            elseif FS.isDir(full) then
                if tracked_under(index, path) then
                    collect_untracked(repo, git_dir, index, path, opts, out, skipped)
                else
                    local named = Pathspec.names(opts.specs, path)
                    local matched = named or (opts.include_dirs and Pathspec.matches(opts.specs, path))
                    if is_repository(full) and opts.force < 2 then
                        if matched then
                            skipped[#skipped + 1] = path .. "/"
                        end
                    elseif Pathspec.reaches_into(opts.specs, path) then
                        collect_untracked(repo, git_dir, index, path, opts, out, skipped)
                    elseif matched and opts.force < 2 and holds_repository(full) then
                        collect_untracked(repo, git_dir, index, path, opts, out, skipped)
                    elseif matched and dir_removable(repo, git_dir, index, path, opts) then
                        out[#out + 1] = path .. "/"
                    elseif matched or (opts.only_ignored and not path_ignored(repo, git_dir, opts, path)) then
                        collect_untracked(repo, git_dir, index, path, opts, out, skipped)
                    end
                end
            else
                local ignored = path_ignored(repo, git_dir, opts, path)
                if wanted_state(opts, ignored) and Pathspec.matches(opts.specs, path) then
                    out[#out + 1] = path
                end
            end
        end
    end
end

local function parse_args(args)
    local opts = {
        force = 0,
        dry_run = false,
        include_dirs = false,
        quiet = false,
        interactive = false,
        no_standard_ignores = false,
        only_ignored = false,
        excludes = {},
        specs = {},
    }
    local pending_exclude = false
    local function letter(c)
        if c == "f" then
            opts.force = opts.force + 1
        elseif c == "d" then
            opts.include_dirs = true
        elseif c == "n" then
            opts.dry_run = true
        elseif c == "q" then
            opts.quiet = true
        elseif c == "i" then
            opts.interactive = true
        elseif c == "x" then
            opts.no_standard_ignores = true
        elseif c == "X" then
            opts.only_ignored = true
        elseif c == "e" then
            pending_exclude = true
        end
    end
    local i = 1
    while i <= #args do
        local arg = args[i]
        if pending_exclude then
            opts.excludes[#opts.excludes + 1] = arg
            pending_exclude = false
        elseif arg == "--" then
            for j = i + 1, #args do
                opts.specs[#opts.specs + 1] = args[j]
            end
            break
        elseif arg == "--force" then
            opts.force = opts.force + 1
        elseif arg == "--dry-run" then
            opts.dry_run = true
        elseif arg == "--quiet" then
            opts.quiet = true
        elseif arg == "--interactive" then
            opts.interactive = true
        elseif arg == "--exclude" then
            pending_exclude = true
        elseif arg:match("^%-%-exclude=") then
            opts.excludes[#opts.excludes + 1] = arg:match("=(.*)$")
        elseif arg:match("^%-[A-Za-z]+$") then
            for c in arg:sub(2):gmatch(".") do
                letter(c)
            end
        elseif arg:sub(1, 1) ~= "-" then
            opts.specs[#opts.specs + 1] = arg
        end
        i = i + 1
    end
    if pending_exclude then
        error("fatal: option 'exclude' requires a value", 0)
    end
    if opts.no_standard_ignores and opts.only_ignored then
        error("fatal: -x and -X cannot be used together", 0)
    end
    return opts
end

local function ask(prompt)
    io.write(prompt)
    io.flush()
    return io.read("*l")
end

local function screen_width()
    local ok, width = pcall(function()
        return (term.getSize())
    end)
    if ok and type(width) == "number" and width > 0 then
        return width
    end
    return 80
end

local function longest(items)
    local width = 0
    for _, item in ipairs(items) do
        if #item > width then
            width = #item
        end
    end
    return width
end

local function pad(text, width)
    return text .. string.rep(" ", width - #text)
end

local function print_columns(items)
    local width = longest(items)
    local columns = math.max(1, math.floor(screen_width() / (width + 2)))
    columns = math.min(columns, #items)
    local rows = math.ceil(#items / columns)
    for row = 1, rows do
        local line = {}
        for column = 1, columns do
            local item = items[(column - 1) * rows + row]
            if item then
                line[#line + 1] = "  " .. pad(item, width)
            end
        end
        print((table.concat(line):gsub("%s+$", "")))
    end
end

local function print_numbered(items, chosen)
    local width = longest(items)
    local digits = math.max(2, #tostring(#items))
    local columns = math.max(1, math.floor(screen_width() / (width + digits + 5)))
    columns = math.min(columns, #items)
    local rows = math.ceil(#items / columns)
    local index = 0
    for _ = 1, rows do
        local line = {}
        for _ = 1, columns do
            index = index + 1
            local item = items[index]
            if item then
                line[#line + 1] = "  " .. (chosen[index] and "*" or " ")
                    .. string.format("%" .. digits .. "d", index) .. ": " .. pad(item, width)
            end
        end
        print((table.concat(line):gsub("%s+$", "")))
    end
end

local function print_items(items)
    print(#items == 1 and "Would remove the following item:" or "Would remove the following items:")
    print_columns(items)
end

local function print_menu()
    print("*** Commands ***")
    print("    1: clean                2: filter by pattern    3: select by numbers")
    print("    4: ask each             5: quit                 6: help")
end

local function print_help()
    print("clean               - start cleaning")
    print("filter by pattern   - exclude items from deletion")
    print("select by numbers   - select items to be deleted by numbers")
    print("ask each            - confirm each deletion (like \"rm -i\")")
    print("quit                - stop cleaning")
    print("help                - this screen")
    print("?                   - help for prompt selection")
end

local function apply_selection(line, chosen, count)
    for token in line:gmatch("[^%s,]+") do
        local wanted = true
        if token:sub(1, 1) == "-" then
            wanted = false
            token = token:sub(2)
        end
        local from, to = token:match("^(%d+)%-(%d+)$")
        if from then
            for n = tonumber(from), tonumber(to) do
                chosen[n] = wanted or nil
            end
        elseif token:match("^%d+$") then
            local n = tonumber(token)
            if n >= 1 and n <= count then
                chosen[n] = wanted or nil
            end
        elseif token == "*" then
            for n = 1, count do
                chosen[n] = wanted or nil
            end
        end
    end
end

local function filter_by_pattern(items)
    while true do
        print_columns(items)
        local line = ask("Input ignore patterns>> ")
        if line == nil or line:match("^%s*$") then
            return items
        end
        local kept = {}
        for _, item in ipairs(items) do
            local dropped = false
            for pattern in line:gmatch("%S+") do
                if Pattern.matches_path(pattern, (item:gsub("/$", ""))) then
                    dropped = true
                end
            end
            if not dropped then
                kept[#kept + 1] = item
            end
        end
        items = kept
        if #items == 0 then
            return items
        end
    end
end

local function select_by_numbers(items)
    local chosen = {}
    while true do
        print_numbered(items, chosen)
        local line = ask("Select items to delete>> ")
        if line == nil or line:match("^%s*$") then
            local kept = {}
            for n, item in ipairs(items) do
                if chosen[n] then
                    kept[#kept + 1] = item
                end
            end
            return kept
        end
        apply_selection(line, chosen, #items)
    end
end

local function ask_each(items)
    local kept = {}
    for _, item in ipairs(items) do
        local line = ask("Remove " .. item .. " [y/N]? ")
        if line == nil then
            return kept
        end
        if line:lower():match("^y") then
            kept[#kept + 1] = item
        end
    end
    return kept
end

local commands = {
    ["1"] = "clean", c = "clean", clean = "clean",
    ["2"] = "filter", f = "filter", filter = "filter",
    ["3"] = "select", s = "select", select = "select",
    ["4"] = "ask", a = "ask", ask = "ask",
    ["5"] = "quit", q = "quit", quit = "quit",
    ["6"] = "help", h = "help", help = "help", ["?"] = "help",
}

local function menu_choice()
    while true do
        print_menu()
        local line = ask("What now> ")
        if line == nil then
            return nil
        end
        line = line:match("^%s*(.-)%s*$"):lower()
        local command = commands[line]
        if command then
            return command
        end
        if line ~= "" then
            print("Huh (" .. line .. ")?")
        end
    end
end

local function interactive_select(items)
    while #items > 0 do
        print_items(items)
        local command = menu_choice()
        if command == nil or command == "quit" then
            print("Bye.")
            return {}
        elseif command == "clean" then
            return items
        elseif command == "filter" then
            items = filter_by_pattern(items)
        elseif command == "select" then
            items = select_by_numbers(items)
        elseif command == "ask" then
            return ask_each(items)
        elseif command == "help" then
            print_help()
        end
    end
    print("No more files to clean, exiting.")
    return {}
end

function Clean.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    cwd = Path.resolve_local(cwd)
    local opts = parse_args(args)
    if opts.force == 0 and not opts.dry_run and not opts.interactive then
        error("fatal: clean.requireForce is true and -f not given: refusing to clean", 0)
    end
    opts.specs = Pathspec.normalize(opts.specs, repo, cwd)

    local index = Objects.read_index(git_dir)
    local files = {}
    local skipped = {}
    collect_untracked(repo, git_dir, index, "", opts, files, skipped)
    table.sort(files)
    table.sort(skipped)

    for _, path in ipairs(skipped) do
        if not opts.quiet then
            print("Skipping repository " .. path)
        end
    end

    if opts.interactive then
        if #files == 0 then
            return
        end
        files = interactive_select(files)
    end

    for _, path in ipairs(files) do
        if opts.dry_run then
            if not opts.quiet then
                print("Would remove " .. path)
            end
        else
            local clean_path = (path:gsub("/$", ""))
            FS.delete_recursive(FS.path_join(repo, clean_path))
            FS.prune_empty_dirs(repo, clean_path)
            if not opts.quiet then
                print("Removing " .. path)
            end
        end
    end
end

function Clean.cli(argv, env)
    return Clean.run(argv, env.cwd)
end

return Clean
