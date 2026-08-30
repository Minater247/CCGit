local ConfigStore = loadModule("lib.config_store")
local FS = loadModule("lib.fs")
local History = loadModule("lib.history")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Util = loadModule("lib.util")

local Tag = {}

local function glob_match(text, pattern, ignore_case)
    if ignore_case then
        text = text:lower()
        pattern = pattern:lower()
    end
    local lua = "^" .. pattern:gsub("([%%%^%$%(%)%.%+%-%[%]])", "%%%1"):gsub("%*", ".*"):gsub("%?", ".") .. "$"
    return text:match(lua) ~= nil
end

local function peel(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    while kind == "tag" do
        local tag = Objects.parse_tag(content)
        if not tag.object then
            return oid, kind
        end
        oid = tag.object
        kind, content = Objects.read_loose(git_dir, oid)
    end
    return oid, kind, content
end

local function message_lines(message)
    local lines = Util.split_lines(message)
    while #lines > 0 and lines[#lines]:match("^%s*$") do
        table.remove(lines)
    end
    return lines
end

local function annotation_lines(git_dir, row)
    local kind, content = Objects.read_loose(git_dir, row.oid)
    if kind == "tag" then
        return message_lines(Objects.parse_tag(content).message)
    end
    local peeled, peeled_kind, peeled_content = peel(git_dir, row.oid)
    local _ = peeled
    if peeled_kind == "commit" then
        return message_lines(Objects.parse_commit(peeled_content).message)
    end
    return {}
end

local function collect_tags(git_dir)
    local rows = {}
    local function walk(prefix, short_prefix)
        local dir = FS.path_join(git_dir, prefix)
        if not FS.exists(dir) then
            return
        end
        for _, name in ipairs(FS.list(dir)) do
            local rel = prefix .. "/" .. name
            local short = short_prefix == "" and name or (short_prefix .. "/" .. name)
            local full = FS.path_join(git_dir, rel)
            if FS.isDir(full) then
                walk(rel, short)
            else
                rows[#rows + 1] = { name = short, ref = rel, oid = Util.trim_newline(FS.read_file(full)) }
            end
        end
    end
    walk("refs/tags", "")
    for ref, oid in pairs(Refs.read_packed(git_dir)) do
        local short = ref:match("^refs/tags/(.+)$")
        if short then
            local seen = false
            for _, row in ipairs(rows) do
                if row.name == short then
                    seen = true
                end
            end
            if not seen then
                rows[#rows + 1] = { name = short, ref = ref, oid = oid }
            end
        end
    end
    table.sort(rows, function(a, b)
        return a.ref < b.ref
    end)
    return rows
end

local function format_value(git_dir, row, atom, abbrev)
    if atom == "refname" then
        return row.ref
    elseif atom == "refname:short" or atom == "refname:lstrip=2" then
        return row.name
    elseif atom == "objectname" then
        return row.oid
    elseif atom == "objectname:short" then
        return row.oid:sub(1, abbrev or 7)
    elseif atom == "objecttype" then
        return (Objects.read_loose(git_dir, row.oid))
    elseif atom == "contents:subject" then
        local subject = {}
        for _, line in ipairs(annotation_lines(git_dir, row)) do
            if line:match("^%s*$") then
                break
            end
            subject[#subject + 1] = line
        end
        return table.concat(subject, " ")
    end
    return ""
end

local function format_line(git_dir, format, row, abbrev)
    return (format:gsub("%%%(([^%)]+)%)", function(atom)
        return format_value(git_dir, row, atom, abbrev)
    end))
end

local function read_message_file(path, cwd)
    if path == "-" then
        return io.read("*a") or ""
    end
    local full = Path.resolve_from(cwd, path)
    if not FS.exists(full) then
        error("fatal: could not open '" .. path .. "' for reading: No such file or directory", 0)
    end
    return FS.read_file(full)
end

local function parse_args(args)
    local opts = { messages = {}, patterns = {}, values = {}, lines = nil }
    local i = 1
    local function value(inline, name)
        if inline then
            return inline
        end
        i = i + 1
        if args[i] == nil then
            error("fatal: option '" .. name .. "' requires a value", 0)
        end
        return args[i]
    end
    while i <= #args do
        local arg = args[i]
        local inline = arg:match("^%-%-[%w%-]+=(.*)$")
        local flag = inline and arg:match("^(%-%-[%w%-]+)=") or arg
        if arg == "--" then
            for j = i + 1, #args do
                opts.values[#opts.values + 1] = args[j]
            end
            break
        elseif flag == "-a" or flag == "--annotate" then
            opts.annotate = true
        elseif flag == "-s" or flag == "--sign" then
            error("fatal: ccgit cannot sign tags", 0)
        elseif flag == "-m" or flag == "--message" then
            opts.messages[#opts.messages + 1] = value(inline, "message")
            opts.annotate = true
        elseif flag == "-F" or flag == "--file" then
            opts.file = value(inline, "file")
            opts.annotate = true
        elseif flag == "-f" or flag == "--force" then
            opts.force = true
        elseif flag == "-d" or flag == "--delete" then
            opts.delete = true
        elseif flag == "-l" or flag == "--list" then
            opts.list = true
        elseif flag == "-i" or flag == "--ignore-case" then
            opts.ignore_case = true
        elseif flag == "-e" or flag == "--edit" then
            opts.edit = true
        elseif flag == "--points-at" then
            opts.points_at = value(inline, "points-at")
            opts.list = true
        elseif flag == "--contains" then
            opts.contains = value(inline, "contains")
            opts.list = true
        elseif flag == "--no-contains" then
            opts.no_contains = value(inline, "no-contains")
            opts.list = true
        elseif flag == "--merged" then
            opts.merged = value(inline, "merged")
            opts.list = true
        elseif flag == "--no-merged" then
            opts.no_merged = value(inline, "no-merged")
            opts.list = true
        elseif flag == "--sort" then
            opts.sort = value(inline, "sort")
            opts.list = true
        elseif flag == "--format" then
            opts.format = value(inline, "format")
            opts.list = true
        elseif flag == "--abbrev" then
            opts.abbrev = tonumber(value(inline, "abbrev"))
        elseif arg:match("^%-n%d*$") then
            opts.lines = tonumber(arg:match("^%-n(%d*)$")) or 1
            opts.list = true
        elseif arg:sub(1, 1) ~= "-" then
            opts.values[#opts.values + 1] = arg
        end
        i = i + 1
    end
    return opts
end

local function tagger_line(git_dir)
    local identity = ConfigStore.require_identity(git_dir)
    return identity.name .. " <" .. identity.email .. "> " .. tostring(Util.unix_time()) .. " +0000"
end

local function write_tag_object(git_dir, name, target, message)
    local kind = Objects.read_loose(git_dir, target)
    local body = "object " .. target .. "\n"
        .. "type " .. kind .. "\n"
        .. "tag " .. name .. "\n"
        .. "tagger " .. tagger_line(git_dir) .. "\n\n"
        .. message:gsub("\n*$", "") .. "\n"
    return Objects.write_loose(git_dir, "tag", body)
end

local function matches_filters(git_dir, row, opts)
    if opts.points_at then
        local wanted = Revision.resolve(git_dir, opts.points_at)
        if peel(git_dir, row.oid) ~= wanted then
            return false
        end
    end
    local function ancestry(rev, want)
        local commit = peel(git_dir, row.oid)
        local other = Revision.resolve(git_dir, rev)
        local contains = commit == other or History.is_ancestor(git_dir, other, commit)
        return contains == want
    end
    if opts.contains and not ancestry(opts.contains, true) then
        return false
    end
    if opts.no_contains and not ancestry(opts.no_contains, false) then
        return false
    end
    if opts.merged then
        local commit = peel(git_dir, row.oid)
        local other = Revision.resolve(git_dir, opts.merged)
        if not (commit == other or History.is_ancestor(git_dir, commit, other)) then
            return false
        end
    end
    if opts.no_merged then
        local commit = peel(git_dir, row.oid)
        local other = Revision.resolve(git_dir, opts.no_merged)
        if commit == other or History.is_ancestor(git_dir, commit, other) then
            return false
        end
    end
    return true
end

local function sorted(rows, key)
    if not key then
        return rows
    end
    local descending = key:sub(1, 1) == "-"
    local atom = descending and key:sub(2) or key
    local function value(row)
        if atom == "objectname" then
            return row.oid
        end
        return row.name
    end
    table.sort(rows, function(a, b)
        if descending then
            return value(a) > value(b)
        end
        return value(a) < value(b)
    end)
    return rows
end

local function list_tags(git_dir, opts)
    local rows = {}
    for _, row in ipairs(collect_tags(git_dir)) do
        local wanted = #opts.values == 0
        for _, pattern in ipairs(opts.values) do
            if glob_match(row.name, pattern, opts.ignore_case) then
                wanted = true
            end
        end
        if wanted and matches_filters(git_dir, row, opts) then
            rows[#rows + 1] = row
        end
    end
    sorted(rows, opts.sort)
    for _, row in ipairs(rows) do
        if opts.format then
            print(format_line(git_dir, opts.format, row, opts.abbrev))
        elseif opts.lines then
            local lines = annotation_lines(git_dir, row)
            print(string.format("%-15s %s", row.name, lines[1] or ""))
            for n = 2, math.min(opts.lines, #lines) do
                print("    " .. lines[n])
            end
        else
            print(row.name)
        end
    end
end

function Tag.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    cwd = Path.resolve_local(cwd)
    local opts = parse_args(args)

    if opts.delete then
        for _, name in ipairs(opts.values) do
            local ref = "refs/tags/" .. name
            Refs.assert_name(ref)
            local oid = Refs.read(git_dir, ref)
            if not oid then
                error("error: tag '" .. name .. "' not found.", 0)
            end
            Refs.delete(git_dir, ref)
            print("Deleted tag '" .. name .. "' (was " .. oid:sub(1, 7) .. ")")
        end
        return
    end

    if opts.list or #opts.values == 0 then
        return list_tags(git_dir, opts)
    end

    local name = opts.values[1]
    local ref = "refs/tags/" .. name
    Refs.assert_name(ref)
    local existing = Refs.read(git_dir, ref)
    if existing and not opts.force then
        error("fatal: tag '" .. name .. "' already exists", 0)
    end
    local rev = opts.values[2] or "HEAD"
    local target = Revision.resolve(git_dir, rev)

    local oid = target
    if opts.annotate then
        local message = table.concat(opts.messages, "\n\n")
        if opts.file then
            message = read_message_file(opts.file, cwd)
        end
        if message:gsub("%s", "") == "" then
            error("fatal: no tag message?", 0)
        end
        oid = write_tag_object(git_dir, name, target, message)
    end
    Refs.write(git_dir, ref, oid, "tag: Created from " .. rev)
    if existing then
        print("Updated tag '" .. name .. "' (was " .. existing:sub(1, 7) .. ")")
    end
end

function Tag.cli(argv, env)
    Tag.run(argv, env.cwd)
end

return Tag
