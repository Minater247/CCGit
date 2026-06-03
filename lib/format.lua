local Scope = loadModule("lib.scope")

local Repo = Scope.Repo
local FS = Scope.FS
local Util = Scope.Util
local Objects = Scope.Objects
local find_repo = Scope.find_repo
local resolve_from = Scope.resolve_from
local resolve_rev = Scope.resolve_rev
local read_config = Scope.read_config
local current_branch = Scope.current_branch
local is_ancestor = Scope.is_ancestor

    local function format_merge_sources(sources)
        if #sources == 1 then
            local source = sources[1]
            if source.kind == "branch" then
                return "branch '" .. source.name .. "'"
            elseif source.kind == "tag" then
                return "tag '" .. source.name .. "'"
            elseif source.kind == "commit" then
                return "commit '" .. source.name .. "'"
            end
            return source.name
        end
        local all_branches = true
        for _, source in ipairs(sources) do
            all_branches = all_branches and source.kind == "branch"
        end
        local labels = {}
        for _, source in ipairs(sources) do
            labels[#labels + 1] = "'" .. source.name .. "'"
        end
        local joined = table.concat(labels, ", ", 1, math.max(#labels - 1, 1))
        if #labels > 1 then
            joined = (#labels == 2 and labels[1] or joined) .. " and " .. labels[#labels]
        end
        if all_branches then
            return "branches " .. joined
        end
        local mixed = {}
        for _, source in ipairs(sources) do
            mixed[#mixed + 1] = format_merge_sources({ source })
        end
        local mixed_joined = table.concat(mixed, ", ", 1, math.max(#mixed - 1, 1))
        if #mixed > 1 then
            mixed_joined = (#mixed == 2 and mixed[1] or mixed_joined) .. " and " .. mixed[#mixed]
        end
        return mixed_joined
    end

    local function merge_message_target(git_dir, into_name)
        local target = into_name or current_branch(git_dir)
        if target == "main" or target == "master" then
            return nil
        end
        return target
    end

    local function parse_fetch_head_line(line)
        local tab = line:find("\t", 1, true)
        if not tab then
            return nil
        end
        local oid = line:sub(1, tab - 1)
        if not oid:match("^%x+$") then
            return nil
        end
        local rest = line:sub(tab + 1)
        if rest:match("^not%-for%-merge") then
            return nil
        end
        local desc = rest:gsub("^\t", "")
        local kind, name = desc:match("^(branch) '([^']+)'")
        if not kind then
            kind, name = desc:match("^(tag) '([^']+)'")
        end
        if not kind then
            name = desc:match("^commit '([^']+)'") or oid
            kind = "commit"
        end
        return { oid = oid, kind = kind, name = name }
    end

    local function config_user_name(git_dir)
        local section
        for _, line in ipairs(Util.split_lines(read_config(git_dir))) do
            local simple = line:match("^%[([^%]]+)%]")
            if simple then
                section = simple
            elseif section == "user" then
                local name = line:match("^%s*name%s=%s(.+)$")
                if name then
                    return name
                end
            end
        end
    end

    local function ident_name(line)
        return line and line:match("^([^<]+)%s+<") and (line:match("^([^<]+)%s+<"):gsub("%s+$", ""))
    end

    local function collect_merge_log_subjects(git_dir, head, oid, limit)
        local subjects = {}
        local authors = {}
        local committers = {}
        local seen_author = {}
        local seen_committer = {}
        local seen = {}
        local function walk(commit_oid)
            if not commit_oid or commit_oid == "" or seen[commit_oid] or #subjects >= limit then
                return
            end
            seen[commit_oid] = true
            if head and is_ancestor(git_dir, commit_oid, head) then
                return
            end
            local kind, content = Objects.read_loose(git_dir, commit_oid)
            if kind ~= "commit" then
                return
            end
            local commit = Objects.parse_commit(content)
            subjects[#subjects + 1] = commit.message:match("([^\n]+)") or ""
            local author = ident_name(content:match("\nauthor ([^\n]+)") or content:match("^author ([^\n]+)"))
            local committer = ident_name(content:match("\ncommitter ([^\n]+)") or content:match("^committer ([^\n]+)"))
            if author and not seen_author[author] then
                authors[#authors + 1] = author
                seen_author[author] = true
            end
            if committer and not seen_committer[committer] then
                committers[#committers + 1] = committer
                seen_committer[committer] = true
            end
            for _, parent in ipairs(commit.parents) do
                walk(parent)
            end
        end
        walk(oid)
        return subjects, authors, committers
    end

    function Repo.fmt_merge_msg(args, cwd)
        local _, git_dir = find_repo(cwd or ".")
        local message
        local into_name
        local log_limit = nil
        local file
        local i = 1
        while i <= #(args or {}) do
            local arg = args[i]
            if arg == "-m" or arg == "--message" then
                message = args[i + 1] or ""
                i = i + 1
            elseif arg:match("^%-%-message=") then
                message = arg:match("=(.*)$") or ""
            elseif arg == "--no-message" then
                message = nil
            elseif arg == "--into-name" then
                into_name = args[i + 1]
                i = i + 1
            elseif arg:match("^%-%-into%-name=") then
                into_name = arg:match("=(.*)$")
            elseif arg == "--log" or arg == "--summary" then
                log_limit = 20
            elseif arg:match("^%-%-log=") then
                log_limit = tonumber(arg:match("=(%d+)$")) or 20
            elseif arg:match("^%-%-summary=") then
                log_limit = tonumber(arg:match("=(%d+)$")) or 20
            elseif arg == "--no-log" or arg == "--no-summary" then
                log_limit = nil
            elseif arg == "-F" or arg == "--file" then
                file = args[i + 1]
                i = i + 1
            elseif arg:match("^%-%-file=") then
                file = arg:match("=(.+)$")
            elseif arg:sub(1, 1) == "-" then
                error("unsupported fmt-merge-msg option: " .. arg)
            end
            i = i + 1
        end
        local input = file and FS.read_file(resolve_from(cwd or ".", file)) or (io.read("*a") or "")
        local sources = {}
        for _, line in ipairs(Util.split_lines(input)) do
            local source = parse_fetch_head_line(line)
            if source then
                sources[#sources + 1] = source
            end
        end
        if #sources == 0 then
            return
        end
        local first = message
        if not first then
            first = "Merge " .. format_merge_sources(sources)
            local target = merge_message_target(git_dir, into_name)
            if target then
                first = first .. " into " .. target
            end
        end
        local out = { first }
        if log_limit and log_limit > 0 then
            local ok, head = pcall(resolve_rev, git_dir, "HEAD")
            head = ok and head or nil
            local user_name = config_user_name(git_dir)
            for _, source in ipairs(sources) do
                local subjects, authors, committers = collect_merge_log_subjects(git_dir, head, source.oid, log_limit)
                if #subjects > 0 then
                    out[#out + 1] = ""
                    for _, author in ipairs(authors) do
                        if author ~= user_name then
                            out[#out + 1] = "# By " .. author
                        end
                    end
                    for _, committer in ipairs(committers) do
                        if committer ~= user_name then
                            out[#out + 1] = "# Via " .. committer
                        end
                    end
                    out[#out + 1] = "* " .. source.name .. ":"
                    for _, subject in ipairs(subjects) do
                        out[#out + 1] = "  " .. subject
                    end
                end
            end
        end
        io.write(table.concat(out, "\n") .. "\n")
    end

    function Repo.column(args)
        local mode = "plain"
        local width = 80
        local indent = ""
        local nl = "\n"
        local padding = 1
        local i = 1
        while i <= #(args or {}) do
            local arg = args[i]
            if arg == "--mode" then
                local value = args[i + 1] or ""
                if value:find("plain", 1, true) then
                    mode = "plain"
                elseif value:find("row", 1, true) then
                    mode = "row"
                else
                    mode = "column"
                end
                i = i + 1
            elseif arg:match("^%-%-mode=") then
                local value = arg:match("=(.*)$") or ""
                if value:find("plain", 1, true) then
                    mode = "plain"
                elseif value:find("row", 1, true) then
                    mode = "row"
                else
                    mode = "column"
                end
            elseif arg == "--no-mode" then
                mode = "plain"
            elseif arg == "--raw-mode" then
                mode = tonumber(args[i + 1] or "0") == 0 and "plain" or "column"
                i = i + 1
            elseif arg == "--width" then
                width = tonumber(args[i + 1]) or width
                i = i + 1
            elseif arg:match("^%-%-width=") then
                width = tonumber(arg:match("=(%d+)$")) or width
            elseif arg == "--no-width" then
                width = 80
            elseif arg == "--indent" then
                indent = args[i + 1] or ""
                i = i + 1
            elseif arg:match("^%-%-indent=") then
                indent = arg:match("=(.*)$") or ""
            elseif arg == "--no-indent" then
                indent = ""
            elseif arg == "--nl" then
                nl = args[i + 1] or ""
                i = i + 1
            elseif arg:match("^%-%-nl=") then
                nl = arg:match("=(.*)$") or ""
            elseif arg == "--no-nl" then
                nl = "\n"
            elseif arg == "--padding" then
                padding = tonumber(args[i + 1]) or padding
                i = i + 1
            elseif arg:match("^%-%-padding=") then
                padding = tonumber(arg:match("=(%d+)$")) or padding
            elseif arg == "--no-padding" then
                padding = 1
            elseif arg == "--command" or arg == "--no-command" then
                if arg == "--command" then
                    i = i + 1
                end
            elseif arg:match("^%-%-command=") then
            elseif arg:sub(1, 1) == "-" then
                error("unsupported column option: " .. arg)
            end
            i = i + 1
        end
        local input = io.read("*a") or ""
        local items = {}
        for _, line in ipairs(Util.split_lines(input)) do
            if line ~= "" then
                items[#items + 1] = line
            end
        end
        if mode == "plain" or #items == 0 then
            for _, item in ipairs(items) do
                io.write(indent .. item .. nl)
            end
            return
        end
        local max_len = 0
        for _, item in ipairs(items) do
            if #item > max_len then
                max_len = #item
            end
        end
        local usable = math.max(1, width - #indent)
        local cols = math.max(1, math.min(#items, math.floor((usable + padding) / (max_len + padding))))
        local rows = math.ceil(#items / cols)
        for row = 1, rows do
            local line = indent
            local used = false
            for col = 1, cols do
                local index
                if mode == "row" then
                    index = (row - 1) * cols + col
                else
                    index = (col - 1) * rows + row
                end
                local item = items[index]
                if item then
                    if used then
                        line = line .. string.rep(" ", padding)
                    end
                    line = line .. item
                    local next_index
                    if mode == "row" then
                        next_index = (row - 1) * cols + col + 1
                    else
                        next_index = col * rows + row
                    end
                    if items[next_index] then
                        line = line .. string.rep(" ", max_len - #item)
                    end
                    used = true
                end
            end
            if used then
                io.write(line .. nl)
            end
        end
    end

return true
