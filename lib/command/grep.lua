local Color = loadModule("lib.color")
local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Pathspec = loadModule("lib.pathspec")
local Regex = loadModule("lib.regex")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")
local Util = loadModule("lib.util")
local Worktree = loadModule("lib.worktree")

local Grep = {}

local function split_lines(text)
    local out = {}
    local pos = 1
    local len = #text
    while pos <= len do
        local nl = text:find("\n", pos, true)
        if not nl then
            out[#out + 1] = text:sub(pos)
            break
        end
        out[#out + 1] = text:sub(pos, nl - 1)
        pos = nl + 1
    end
    return out
end

local function is_binary(text)
    return text:sub(1, 8000):find("\0", 1, true) ~= nil
end

local function is_funcname(line)
    local b = line:byte(1)
    if not b then
        return false
    end
    return Regex.ctype.alpha(b) or b == 95 or b == 36
end

local function default_options()
    return {
        mode = "bre",
        icase = false,
        word = false,
        invert = false,
        text = false,
        skip_binary = false,
        line_number = false,
        column = false,
        show_name = nil,
        full_name = false,
        files_with_matches = false,
        files_without_match = false,
        count = false,
        only_matching = false,
        null = false,
        quiet = false,
        heading = false,
        brk = false,
        all_match = false,
        show_function = false,
        function_context = false,
        cached = false,
        no_index = false,
        untracked = false,
        exclude_standard = true,
        recursive = true,
        max_depth = nil,
        max_count = nil,
        before = 0,
        after = 0,
        color = nil,
    }
end

local value_shorts = { e = true, f = true, m = true, A = true, B = true, C = true }

local function parse_args(args, cwd)
    local opts = default_options()
    local terms = {}
    local free = {}
    local paths = {}
    local dashdash = false
    local expression = true
    local i = 1

    local function unknown(name)
        error("error: unknown switch `" .. tostring(name) .. "'\n" ..
            "usage: git grep [<options>] [-e] <pattern> [<rev>...] [[--] <path>...]", 0)
    end

    local function need_value(name)
        i = i + 1
        local value = args[i]
        if value == nil then
            error("error: switch `" .. name .. "' requires a value", 0)
        end
        return value
    end

    local function add_pattern(text)
        terms[#terms + 1] = { kind = "pattern", text = text }
    end

    local function add_file(file)
        local resolved = Path.resolve_from(cwd, file)
        if not FS.exists(resolved) then
            error("fatal: cannot open '" .. file .. "'", 0)
        end
        for _, line in ipairs(split_lines(FS.read_file(resolved))) do
            add_pattern(line)
        end
    end

    local function short_value(c, value)
        if c == "e" then
            add_pattern(value)
        elseif c == "f" then
            add_file(value)
        elseif c == "m" then
            opts.max_count = tonumber(value)
        elseif c == "A" then
            opts.after = tonumber(value) or 0
        elseif c == "B" then
            opts.before = tonumber(value) or 0
        elseif c == "C" then
            opts.before = tonumber(value) or 0
            opts.after = opts.before
        end
    end

    local function short_flag(c, arg)
        if c == "i" then
            opts.icase = true
        elseif c == "w" then
            opts.word = true
        elseif c == "v" then
            opts.invert = true
        elseif c == "a" then
            opts.text = true
        elseif c == "I" then
            opts.skip_binary = true
        elseif c == "n" then
            opts.line_number = true
        elseif c == "h" then
            opts.show_name = false
        elseif c == "H" then
            opts.show_name = true
        elseif c == "l" then
            opts.files_with_matches = true
        elseif c == "L" then
            opts.files_without_match = true
        elseif c == "c" then
            opts.count = true
        elseif c == "o" then
            opts.only_matching = true
        elseif c == "z" then
            opts.null = true
        elseif c == "q" then
            opts.quiet = true
        elseif c == "E" then
            opts.mode = "ere"
        elseif c == "G" then
            opts.mode = "bre"
        elseif c == "F" then
            opts.mode = "fixed"
        elseif c == "r" then
            opts.recursive = true
        elseif c == "p" then
            opts.show_function = true
        elseif c == "W" then
            opts.function_context = true
        else
            unknown(c)
        end
    end

    while i <= #args do
        local arg = args[i]
        if dashdash then
            paths[#paths + 1] = arg
        elseif arg == "--" then
            dashdash = true
            expression = false
        elseif expression and (arg == "--and" or arg == "--or" or arg == "--not" or arg == "(" or arg == ")") then
            terms[#terms + 1] = { kind = arg }
        elseif arg:sub(1, 2) == "--" then
            local inline = arg:match("^%-%-[%w%-]+=(.*)$")
            local flag = inline and arg:match("^(%-%-[%w%-]+)=") or arg
            if flag == "--cached" then
                opts.cached = true
            elseif flag == "--no-cached" then
                opts.cached = false
            elseif flag == "--no-index" then
                opts.no_index = true
            elseif flag == "--index" then
                opts.no_index = false
            elseif flag == "--untracked" then
                opts.untracked = true
            elseif flag == "--no-untracked" then
                opts.untracked = false
            elseif flag == "--exclude-standard" then
                opts.exclude_standard = true
            elseif flag == "--no-exclude-standard" then
                opts.exclude_standard = false
            elseif flag == "--invert-match" then
                opts.invert = true
            elseif flag == "--no-invert-match" then
                opts.invert = false
            elseif flag == "--ignore-case" then
                opts.icase = true
            elseif flag == "--no-ignore-case" then
                opts.icase = false
            elseif flag == "--word-regexp" then
                opts.word = true
            elseif flag == "--no-word-regexp" then
                opts.word = false
            elseif flag == "--text" then
                opts.text = true
            elseif flag == "--no-text" then
                opts.text = false
            elseif flag == "--recursive" then
                opts.recursive = true
            elseif flag == "--no-recursive" then
                opts.recursive = false
            elseif flag == "--max-depth" then
                opts.max_depth = tonumber(inline or need_value("max-depth"))
            elseif flag == "--extended-regexp" then
                opts.mode = "ere"
            elseif flag == "--basic-regexp" then
                opts.mode = "bre"
            elseif flag == "--fixed-strings" then
                opts.mode = "fixed"
            elseif flag == "--line-number" then
                opts.line_number = true
            elseif flag == "--no-line-number" then
                opts.line_number = false
            elseif flag == "--column" then
                opts.column = true
            elseif flag == "--no-column" then
                opts.column = false
            elseif flag == "--full-name" then
                opts.full_name = true
            elseif flag == "--no-full-name" then
                opts.full_name = false
            elseif flag == "--files-with-matches" or flag == "--name-only" then
                opts.files_with_matches = true
            elseif flag == "--files-without-match" then
                opts.files_without_match = true
            elseif flag == "--null" then
                opts.null = true
            elseif flag == "--only-matching" then
                opts.only_matching = true
            elseif flag == "--no-only-matching" then
                opts.only_matching = false
            elseif flag == "--count" then
                opts.count = true
            elseif flag == "--color" then
                opts.color = inline or "always"
            elseif flag == "--no-color" then
                opts.color = "never"
            elseif flag == "--break" then
                opts.brk = true
            elseif flag == "--no-break" then
                opts.brk = false
            elseif flag == "--heading" then
                opts.heading = true
            elseif flag == "--no-heading" then
                opts.heading = false
            elseif flag == "--context" then
                opts.before = tonumber(inline or need_value("context")) or 0
                opts.after = opts.before
            elseif flag == "--before-context" then
                opts.before = tonumber(inline or need_value("before-context")) or 0
            elseif flag == "--after-context" then
                opts.after = tonumber(inline or need_value("after-context")) or 0
            elseif flag == "--show-function" then
                opts.show_function = true
            elseif flag == "--function-context" then
                opts.function_context = true
            elseif flag == "--quiet" then
                opts.quiet = true
            elseif flag == "--all-match" then
                opts.all_match = true
            elseif flag == "--max-count" then
                opts.max_count = tonumber(inline or need_value("max-count"))
            elseif flag == "--threads" then
                if not inline then
                    need_value("threads")
                end
            elseif flag == "--textconv" or flag == "--no-textconv" or flag == "--ext-grep" or flag == "--no-ext-grep" then
                opts.textconv = flag == "--textconv"
            else
                unknown(arg)
            end
        elseif arg:sub(1, 1) == "-" and #arg > 1 then
            local j = 2
            while j <= #arg do
                local c = arg:sub(j, j)
                local digits = arg:match("^(%d+)", j)
                if digits then
                    opts.before = tonumber(digits)
                    opts.after = opts.before
                    j = j + #digits
                elseif value_shorts[c] then
                    local value = arg:sub(j + 1)
                    if value == "" then
                        value = need_value("-" .. c)
                    end
                    short_value(c, value)
                    j = #arg + 1
                else
                    short_flag(c, arg)
                    j = j + 1
                end
            end
        elseif expression and #terms == 0 then
            add_pattern(arg)
            expression = false
        else
            expression = false
            free[#free + 1] = arg
        end
        i = i + 1
    end
    return opts, terms, free, paths
end

local function parse_expression(terms)
    local pos = 1
    local parse_or

    local function parse_primary()
        local token = terms[pos]
        if not token then
            return nil
        end
        if token.kind == "pattern" then
            pos = pos + 1
            return { kind = "leaf", text = token.text }
        end
        if token.kind == "(" then
            pos = pos + 1
            local node = parse_or()
            if not node then
                error("fatal: unmatched ( for expression group", 0)
            end
            if not terms[pos] or terms[pos].kind ~= ")" then
                error("fatal: unmatched ( for expression group", 0)
            end
            pos = pos + 1
            return node
        end
        return nil
    end

    local function parse_not()
        local token = terms[pos]
        if token and token.kind == "--not" then
            pos = pos + 1
            local node = parse_not()
            if not node then
                error("fatal: --not not followed by pattern expression", 0)
            end
            return { kind = "not", child = node }
        end
        return parse_primary()
    end

    local function parse_and()
        local node = parse_not()
        if not node then
            return nil
        end
        while terms[pos] and terms[pos].kind == "--and" do
            pos = pos + 1
            local right = parse_not()
            if not right then
                error("fatal: --and not followed by pattern expression", 0)
            end
            node = { kind = "and", left = node, right = right }
        end
        return node
    end

    parse_or = function()
        local node = parse_and()
        if not node then
            return nil
        end
        local branches = { node }
        while terms[pos] do
            local token = terms[pos]
            if token.kind == "--or" then
                pos = pos + 1
                local right = parse_and()
                if not right then
                    error("fatal: --or not followed by pattern expression", 0)
                end
                branches[#branches + 1] = right
            elseif token.kind == "pattern" or token.kind == "(" or token.kind == "--not" then
                branches[#branches + 1] = parse_and()
            else
                break
            end
        end
        if #branches == 1 then
            return branches[1]
        end
        return { kind = "or", branches = branches }
    end

    if terms[1] and (terms[1].kind == "--and" or terms[1].kind == "--or") then
        error("fatal: " .. terms[1].kind .. " not preceded by pattern expression", 0)
    end
    local root = parse_or()
    if not root then
        return nil
    end
    if terms[pos] then
        if terms[pos].kind == ")" then
            error("fatal: unmatched ) for expression group", 0)
        end
        error("fatal: " .. terms[pos].kind .. " not preceded by pattern expression", 0)
    end
    return root
end

local function compile_leaves(node, opts, leaves)
    if node.kind == "leaf" then
        local prog, err
        if opts.mode == "fixed" then
            prog = Regex.literal(node.text, { icase = opts.icase })
        else
            prog, err = Regex.compile(node.text, { mode = opts.mode, icase = opts.icase })
        end
        if not prog then
            error("fatal: command line, '" .. node.text .. "': " .. tostring(err), 0)
        end
        node.prog = prog
        leaves[#leaves + 1] = node
    elseif node.kind == "not" then
        compile_leaves(node.child, opts, leaves)
    elseif node.kind == "and" then
        compile_leaves(node.left, opts, leaves)
        compile_leaves(node.right, opts, leaves)
    elseif node.kind == "or" then
        for _, branch in ipairs(node.branches) do
            compile_leaves(branch, opts, leaves)
        end
    end
end

local function top_terms(node, out)
    if node.kind == "or" then
        for _, branch in ipairs(node.branches) do
            out[#out + 1] = branch
        end
    else
        out[#out + 1] = node
    end
    return out
end

local function leaf_find(node, line, word, init)
    local from, stop = node.prog:find(line, init or 1)
    if not word then
        return from, stop
    end
    while from do
        local before = from > 1 and line:byte(from - 1) or nil
        local after = stop < #line and line:byte(stop + 1) or nil
        local open = not before or not Regex.ctype.word(before)
        local close = not after or not Regex.ctype.word(after)
        if open and close then
            return from, stop
        end
        from, stop = node.prog:find(line, from + 1)
    end
    return nil
end

local function eval_node(node, line, word, hits)
    if node.kind == "leaf" then
        local from = leaf_find(node, line, word)
        if from and hits then
            hits[node] = true
        end
        return from ~= nil
    elseif node.kind == "not" then
        return not eval_node(node.child, line, word, hits)
    elseif node.kind == "and" then
        local left = eval_node(node.left, line, word, hits)
        local right = eval_node(node.right, line, word, hits)
        return left and right
    elseif node.kind == "or" then
        local result = false
        for _, branch in ipairs(node.branches) do
            if eval_node(branch, line, word, hits) then
                result = true
            end
        end
        return result
    end
    return false
end

local function line_matches(leaves, line, word)
    local out = {}
    for _, leaf in ipairs(leaves) do
        local init = 1
        while true do
            local from, stop = leaf_find(leaf, line, word, init)
            if not from then
                break
            end
            out[#out + 1] = { from = from, stop = stop }
            init = stop >= from and stop + 1 or from + 1
        end
    end
    table.sort(out, function(a, b)
        if a.from ~= b.from then
            return a.from < b.from
        end
        return a.stop > b.stop
    end)
    local kept = {}
    local reach = 0
    for _, span in ipairs(out) do
        if span.from > reach then
            kept[#kept + 1] = span
            reach = span.stop
        end
    end
    return kept
end

local function list_worktree(root, prefix, out, depth, max_depth)
    for _, name in ipairs(FS.list(FS.path_join(root, prefix))) do
        if not (prefix == "" and name == ".git") then
            local rel = prefix == "" and name or (prefix .. "/" .. name)
            local full = FS.path_join(root, rel)
            if FS.isDir(full) then
                if not max_depth or depth < max_depth then
                    list_worktree(root, rel, out, depth + 1, max_depth)
                end
            else
                out[#out + 1] = rel
            end
        end
    end
end

local function depth_of(path)
    local depth = 0
    for _ in path:gmatch("/") do
        depth = depth + 1
    end
    return depth
end

local function sorted_keys(map)
    local out = {}
    for key in pairs(map) do
        out[#out + 1] = key
    end
    table.sort(out)
    return out
end

local function collect_sources(opts, ctx)
    local sources = {}
    local git_dir = ctx.git_dir
    if #ctx.revs > 0 then
        for _, rev in ipairs(ctx.revs) do
            local tree = Revision.resolve_tree(git_dir, rev.name)
            local entries = Tree.to_index(git_dir, tree, "", {})
            for _, path in ipairs(sorted_keys(entries)) do
                sources[#sources + 1] = { path = path, rev = rev.name, oid = entries[path].oid }
            end
        end
        return sources
    end
    if opts.no_index then
        local files = {}
        list_worktree(ctx.search_root, "", files, 0, opts.max_depth)
        table.sort(files)
        for _, path in ipairs(files) do
            sources[#sources + 1] = { path = path, file = FS.path_join(ctx.search_root, path) }
        end
        return sources
    end
    local index = Objects.read_index(git_dir)
    local seen = {}
    for _, path in ipairs(sorted_keys(index)) do
        seen[path] = true
        if opts.cached then
            sources[#sources + 1] = { path = path, oid = index[path].oid }
        else
            local full = FS.path_join(ctx.repo, path)
            if FS.exists(full) then
                sources[#sources + 1] = { path = path, file = full }
            end
        end
    end
    if opts.untracked and not opts.cached then
        local files = {}
        if opts.exclude_standard then
            Worktree.list_files(ctx.repo, "", files, nil, { git_dir = git_dir, index = index })
        else
            list_worktree(ctx.repo, "", files, 0, nil)
        end
        local extra = {}
        for _, path in ipairs(files) do
            if not seen[path] then
                extra[#extra + 1] = { path = path, file = FS.path_join(ctx.repo, path) }
            end
        end
        for _, entry in ipairs(extra) do
            sources[#sources + 1] = entry
        end
        table.sort(sources, function(a, b)
            return a.path < b.path
        end)
    end
    return sources
end

local function read_source(ctx, source)
    if source.file then
        return FS.read_file(source.file)
    end
    local kind, content = Objects.read_loose(ctx.git_dir, source.oid)
    if kind ~= "blob" then
        return nil
    end
    return content
end

local Printer = {}
Printer.__index = Printer

local function new_printer(opts, use_color)
    return setmetatable({
        opts = opts,
        color = use_color,
        shown = false,
        last_line = nil,
        file_started = false,
        context = opts.before > 0 or opts.after > 0 or opts.function_context or opts.show_function,
    }, Printer)
end

function Printer:emit(name, text)
    Color.print(self.color and name ~= nil, name or "help", text)
end

function Printer:full_name(source)
    if source.rev then
        return source.rev .. ":" .. source.display
    end
    return source.display
end

function Printer:name_prefix(source, sep)
    if not self.opts.show_name then
        return ""
    end
    if self.opts.null then
        return self:full_name(source) .. "\0"
    end
    return self:full_name(source) .. sep
end

function Printer:reset()
    self.file_started = false
    self.last_line = nil
end

function Printer:start_file(source)
    if self.file_started then
        return
    end
    self.file_started = true
    if self.opts.heading then
        if self.shown and self.opts.brk then
            self:emit(nil, "")
        end
        if self.opts.show_name then
            self:emit("grep_filename", self:full_name(source))
        end
    elseif self.opts.brk and self.shown then
        self:emit(nil, "")
    elseif self.shown and self.context then
        self:emit(nil, "--")
    end
    self.shown = true
end

function Printer:line(source, number, text, sep, slot, column)
    self:start_file(source)
    if self.context and self.last_line and number > self.last_line + 1 then
        self:emit(nil, "--")
    end
    local opts = self.opts
    local out = opts.heading and "" or self:name_prefix(source, sep)
    if opts.line_number then
        out = out .. tostring(number) .. (opts.null and "\0" or sep)
    end
    if column then
        out = out .. tostring(column) .. (opts.null and "\0" or sep)
    end
    self:emit(slot, out .. text)
    self.last_line = number
    self.shown = true
end

function Printer:name_only(source)
    self:emit("grep_filename", self:full_name(source) .. (self.opts.null and "\0" or ""))
    self.shown = true
end

function Printer:counted(source, count)
    self:emit(nil, self:name_prefix(source, ":") .. tostring(count))
    self.shown = true
end

local function funcname_line(lines, from)
    for n = from, 1, -1 do
        if is_funcname(lines[n]) then
            return n
        end
    end
    return nil
end

local function function_range(lines, number)
    local start = funcname_line(lines, number) or 1
    local stop = #lines
    for n = start + 1, #lines do
        if is_funcname(lines[n]) then
            stop = n - 1
            break
        end
    end
    return start, stop
end

local function search_source(ctx, source, printer)
    local opts = ctx.opts
    local content = read_source(ctx, source)
    if not content then
        return false
    end
    local binary = not opts.text and is_binary(content)
    if binary and opts.skip_binary then
        return false
    end
    local lines = split_lines(content)
    local hits = opts.all_match and {} or nil
    local matched = {}
    local count = 0
    for number, line in ipairs(lines) do
        local hit = eval_node(ctx.expression, line, opts.word, hits)
        if opts.invert then
            hit = not hit
        end
        if hit then
            count = count + 1
            if opts.max_count and count > opts.max_count then
                count = count - 1
                break
            end
            matched[#matched + 1] = number
        end
    end
    if opts.all_match and #matched > 0 then
        for _, term in ipairs(ctx.terms) do
            local ok = false
            for _, leaf in ipairs(term.leaves) do
                if hits[leaf] then
                    ok = true
                end
            end
            if not ok then
                return false
            end
        end
    end
    if opts.files_without_match then
        if #matched == 0 and not opts.quiet then
            printer:name_only(source)
        end
        return #matched == 0
    end
    if #matched == 0 then
        return false
    end
    if opts.quiet then
        return true
    end
    if opts.files_with_matches then
        printer:name_only(source)
        return true
    end
    if opts.count then
        printer:counted(source, count)
        return true
    end
    printer:reset()
    if binary then
        printer:emit(nil, "Binary file " .. printer:full_name(source) .. " matches")
        printer.shown = true
        return true
    end
    local wanted = {}
    local order = {}
    local function want(number, kind)
        if number < 1 or number > #lines then
            return
        end
        if wanted[number] == nil then
            order[#order + 1] = number
            wanted[number] = kind
        elseif kind == "match" then
            wanted[number] = kind
        end
    end
    for _, number in ipairs(matched) do
        if opts.function_context then
            local start, stop = function_range(lines, number)
            for n = start, stop do
                want(n, n == number and "match" or "context")
            end
        else
            for n = number - opts.before, number + opts.after do
                want(n, n == number and "match" or "context")
            end
        end
        if opts.show_function and not opts.function_context then
            local head = funcname_line(lines, number - 1)
            if head and not wanted[head] then
                want(head, "function")
            end
        end
    end
    table.sort(order)
    for _, number in ipairs(order) do
        local kind = wanted[number]
        local line = lines[number]
        local sep = kind == "match" and ":" or (kind == "function" and "=" or "-")
        local slot = kind == "match" and "grep_match" or nil
        local column
        if opts.column and kind == "match" and not opts.invert then
            local spans = line_matches(ctx.leaves, line, opts.word)
            column = spans[1] and spans[1].from or nil
        end
        if opts.only_matching and kind == "match" and not opts.invert then
            for _, span in ipairs(line_matches(ctx.leaves, line, opts.word)) do
                printer:line(source, number, line:sub(span.from, span.stop), sep, slot, column)
            end
        else
            printer:line(source, number, line, sep, slot, column)
        end
    end
    return true
end

function Grep.run(args, cwd)
    local opts, terms, free, paths = parse_args(args, cwd)
    local repo, git_dir
    if opts.no_index then
        local found_repo, found_git_dir = Path.find_repo(cwd)
        repo, git_dir = found_repo or cwd, found_git_dir
    else
        repo, git_dir = Path.require_repo(cwd)
    end
    local expression = parse_expression(terms)
    if not expression then
        error("usage: git grep [<options>] [-e] <pattern> [<rev>...] [[--] <path>...]", 0)
    end
    local leaves = {}
    compile_leaves(expression, opts, leaves)
    local top = top_terms(expression, {})
    for _, term in ipairs(top) do
        term.leaves = {}
        compile_leaves(term, opts, term.leaves)
    end

    local revs = {}
    local extra_paths = {}
    local in_paths = false
    for _, value in ipairs(free) do
        local resolved = nil
        if not in_paths and git_dir and not opts.no_index then
            local ok, oid = pcall(Revision.resolve_tree, git_dir, value)
            if ok and oid then
                resolved = oid
            end
        end
        if resolved then
            revs[#revs + 1] = { name = value, tree = resolved }
        else
            in_paths = true
            local full = Path.resolve_from(cwd, value)
            if not FS.exists(full) and not value:find("[%*%?%[]") then
                error("fatal: ambiguous argument '" .. value .. "': unknown revision or path not in the working tree.\n" ..
                    "Use '--' to separate paths from revisions, like this:\n" ..
                    "'git <command> [<revision>...] -- [<file>...]'", 0)
            end
            extra_paths[#extra_paths + 1] = value
        end
    end
    for _, value in ipairs(paths) do
        extra_paths[#extra_paths + 1] = value
    end

    local search_root = opts.no_index and cwd or repo
    local prefix = ""
    if not opts.no_index and repo ~= cwd then
        local ok, rel = pcall(Path.relpath, repo, cwd)
        if ok and rel ~= "." then
            prefix = rel
        end
    end
    local specs = Pathspec.normalize(extra_paths, search_root, cwd)
    if #specs == 0 and prefix ~= "" then
        specs = { prefix }
    end
    if opts.show_name == nil then
        opts.show_name = true
    end

    local ctx = {
        opts = opts,
        repo = repo,
        git_dir = git_dir,
        search_root = search_root,
        revs = revs,
        expression = expression,
        leaves = leaves,
        terms = top,
    }
    local use_color = Color.enabled(git_dir, "grep", opts.color)
    local printer = new_printer(opts, use_color)
    local found = false
    local max_depth = opts.max_depth
    if not opts.recursive then
        max_depth = 0
    end
    for _, source in ipairs(collect_sources(opts, ctx)) do
        local keep = Pathspec.matches(specs, source.path)
        if keep and max_depth then
            local base = prefix == "" and source.path or source.path:sub(#prefix + 2)
            if depth_of(base) > max_depth then
                keep = false
            end
        end
        if keep then
            source.display = source.path
            if prefix ~= "" and not opts.full_name and source.path:sub(1, #prefix + 1) == prefix .. "/" then
                source.display = source.path:sub(#prefix + 2)
            end
            if search_source(ctx, source, printer) then
                found = true
                if opts.quiet then
                    return 0
                end
            end
        end
    end
    if not found then
        return 1
    end
    return 0
end

function Grep.cli(argv, env)
    return Grep.run(argv, env.cwd)
end

return Grep
