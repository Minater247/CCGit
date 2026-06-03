local Scope = loadModule("lib.scope")

local Repo = Scope.Repo
local FS = Scope.FS
local Util = Scope.Util
local resolve_from = Scope.resolve_from

    local function mailsplit_unescape_mboxrd(message)
        message = message:gsub("^(>+)From ", function(prefix)
            return prefix:sub(2) .. "From "
        end)
        return (message:gsub("\n(>+)From ", function(prefix)
            return "\n" .. prefix:sub(2) .. "From "
        end))
    end

    local function mailsplit_mbox(data, allow_bare, keep_cr, mboxrd)
        if not keep_cr then
            data = data:gsub("\r\n", "\n")
        end
        if data == "" then
            return {}
        end
        if data:sub(1, 5) ~= "From " then
            if allow_bare then
                return { mboxrd and mailsplit_unescape_mboxrd(data) or data }
            end
            error("corrupt mailbox")
        end
        local messages = {}
        local start = 1
        while true do
            local sep = data:find("\nFrom ", start + 1, true)
            if not sep then
                local message = data:sub(start)
                messages[#messages + 1] = mboxrd and mailsplit_unescape_mboxrd(message) or message
                break
            end
            local message = data:sub(start, sep)
            messages[#messages + 1] = mboxrd and mailsplit_unescape_mboxrd(message) or message
            start = sep + 1
        end
        return messages
    end

    local function mailsplit_maildir(path, keep_cr)
        local messages = {}
        local function add_dir(name)
            local dir = FS.path_join(path, name)
            if not FS.exists(dir) or not FS.isDir(dir) then
                return
            end
            local files = FS.list(dir)
            table.sort(files)
            for _, file in ipairs(files) do
                local full = FS.path_join(dir, file)
                if not FS.isDir(full) then
                    local data = FS.read_file(full)
                    if not keep_cr then
                        data = data:gsub("\r\n", "\n")
                    end
                    messages[#messages + 1] = data
                end
            end
        end
        add_dir("cur")
        add_dir("new")
        return messages
    end

    function Repo.mailsplit(args, cwd)
        local out_dir
        local digits = 4
        local offset = 0
        local allow_bare = false
        local keep_cr = false
        local mboxrd = false
        local inputs = {}
        local i = 1
        while i <= #(args or {}) do
            local arg = args[i]
            if arg == "--" then
                for j = i + 1, #args do
                    inputs[#inputs + 1] = args[j]
                end
                break
            elseif arg == "-b" then
                allow_bare = true
            elseif arg == "--keep-cr" then
                keep_cr = true
            elseif arg == "--mboxrd" then
                mboxrd = true
            elseif arg == "-o" then
                out_dir = args[i + 1]
                i = i + 1
            elseif arg:match("^%-o.+") then
                out_dir = arg:sub(3)
            elseif arg == "-d" then
                digits = tonumber(args[i + 1]) or digits
                i = i + 1
            elseif arg:match("^%-d%d+$") then
                digits = tonumber(arg:sub(3)) or digits
            elseif arg == "-f" then
                offset = tonumber(args[i + 1]) or offset
                i = i + 1
            elseif arg:match("^%-f%d+$") then
                offset = tonumber(arg:sub(3)) or offset
            elseif arg:sub(1, 1) == "-" then
                error("unsupported mailsplit option: " .. arg)
            else
                inputs[#inputs + 1] = arg
            end
            i = i + 1
        end
        if not out_dir then
            error("usage: git mailsplit -o<directory> [(<mbox>|<Maildir>)...]")
        end
        local resolved_out = resolve_from(cwd or ".", out_dir)
        FS.ensure_dir(resolved_out)
        local messages = {}
        if #inputs == 0 then
            local data = io.read("*a") or ""
            for _, message in ipairs(mailsplit_mbox(data, allow_bare, keep_cr, mboxrd)) do
                messages[#messages + 1] = message
            end
        else
            for _, input in ipairs(inputs) do
                local path = resolve_from(cwd or ".", input)
                local batch
                if FS.isDir(path) then
                    batch = mailsplit_maildir(path, keep_cr)
                else
                    batch = mailsplit_mbox(FS.read_file(path), allow_bare, keep_cr, mboxrd)
                end
                for _, message in ipairs(batch) do
                    messages[#messages + 1] = message
                end
            end
        end
        for n, message in ipairs(messages) do
            local name = string.format("%0" .. tostring(digits) .. "d", offset + n)
            FS.write_file(FS.path_join(resolved_out, name), message)
        end
        print(tostring(#messages))
    end

    local function parse_mail_headers(lines)
        local headers = {}
        local i = 1
        local current
        while i <= #lines do
            local line = lines[i]
            if line == "" then
                return headers, i + 1
            end
            if line:match("^%s") and current then
                headers[current] = headers[current] .. " " .. line:gsub("^%s+", "")
            else
                local key, value = line:match("^([^:]+):%s*(.*)$")
                if key then
                    current = key:lower()
                    headers[current] = value
                end
            end
            i = i + 1
        end
        return headers, i
    end

    local function clean_mail_subject(subject, keep_subject, keep_non_patch_brackets)
        subject = tostring(subject or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if keep_subject then
            return subject
        end
        local preserved = {}
        while true do
            local changed = false
            local stripped = subject:match("^[Rr][Ee]:%s*(.+)$")
            if stripped then
                subject = stripped
                changed = true
            end
            stripped = subject:match("^:%s*(.+)$")
            if stripped then
                subject = stripped
                changed = true
            end
            local bracket, rest = subject:match("^%[([^%]]*)%]%s*(.*)$")
            if bracket then
                if keep_non_patch_brackets and not bracket:upper():find("PATCH", 1, true) then
                    preserved[#preserved + 1] = "[" .. bracket .. "]"
                    subject = rest
                    changed = true
                elseif (not keep_non_patch_brackets) or bracket:upper():find("PATCH", 1, true) then
                    subject = rest
                    changed = true
                end
            end
            subject = subject:gsub("^%s+", ""):gsub("%s+$", "")
            if not changed then
                break
            end
        end
        subject = subject:gsub("%s+", " ")
        if #preserved > 0 then
            return table.concat(preserved, " ") .. (subject ~= "" and (" " .. subject) or "")
        end
        return subject
    end

    local function mail_author(from)
        from = tostring(from or ""):gsub("^%s+", ""):gsub("%s+$", "")
        local name, email = from:match('^"?([^"<]*)"?%s*<([^>]+)>')
        if email then
            return (name:gsub("%s+$", "")), email
        end
        email = from:match("<?([^%s<>@]+@[^%s<>]+)>?")
        return email or from, email or from
    end

    local function find_patch_start(lines, start_index)
        for i = start_index, #lines do
            if lines[i] == "---" or lines[i]:match("^diff %-%-git ") then
                return i
            end
        end
        return #lines + 1
    end

    local function apply_mail_scissors(lines, start_index)
        for i = start_index, #lines do
            if lines[i]:find(">8", 1, true) or lines[i]:find("8<", 1, true) then
                return i + 1
            end
        end
        return start_index
    end

    function Repo.mailinfo(args, cwd)
        local keep_subject = false
        local keep_non_patch_brackets = false
        local copy_message_id = false
        local scissors = false
        local paths = {}
        local i = 1
        while i <= #(args or {}) do
            local arg = args[i]
            if arg == "-k" then
                keep_subject = true
            elseif arg == "-b" then
                keep_non_patch_brackets = true
            elseif arg == "-m" or arg == "--message-id" then
                copy_message_id = true
            elseif arg == "--no-message-id" then
                copy_message_id = false
            elseif arg == "--scissors" then
                scissors = true
            elseif arg == "--no-scissors" then
                scissors = false
            elseif arg == "-u" or arg == "-n" then
            elseif arg == "--encoding" then
                i = i + 1
            elseif arg:match("^%-%-encoding=") then
            elseif arg == "--quoted-cr" then
                local action = args[i + 1]
                if action ~= "nowarn" and action ~= "warn" and action ~= "strip" then
                    error("bad --quoted-cr value: " .. tostring(action))
                end
                i = i + 1
            elseif arg:match("^%-%-quoted%-cr=") then
                local action = arg:match("=(.+)$")
                if action ~= "nowarn" and action ~= "warn" and action ~= "strip" then
                    error("bad --quoted-cr value: " .. tostring(action))
                end
            elseif arg:sub(1, 1) == "-" then
                error("unsupported mailinfo option: " .. arg)
            else
                paths[#paths + 1] = arg
            end
            i = i + 1
        end
        if #paths ~= 2 then
            error("usage: git mailinfo [options] <msg> <patch>")
        end
        local data = io.read("*a") or ""
        data = data:gsub("\r\n", "\n")
        local lines = Util.split_lines(data)
        if data:sub(-1) == "\n" and lines[#lines] == "" then
            table.remove(lines)
        end
        local headers, body_start = parse_mail_headers(lines)
        if scissors then
            body_start = apply_mail_scissors(lines, body_start)
        end
        local patch_start = find_patch_start(lines, body_start)
        local msg_lines = {}
        for n = body_start, patch_start - 1 do
            msg_lines[#msg_lines + 1] = lines[n]
        end
        while #msg_lines > 0 and msg_lines[#msg_lines] == "" do
            table.remove(msg_lines)
        end
        local has_patch = patch_start <= #lines
        local msg = ""
        if #msg_lines > 0 then
            msg = table.concat(msg_lines, "\n") .. (has_patch and "\n\n" or "\n")
        end
        if copy_message_id and headers["message-id"] then
            msg = msg .. "Message-ID: " .. headers["message-id"] .. "\n"
        end
        local patch_lines = {}
        for n = patch_start, #lines do
            patch_lines[#patch_lines + 1] = lines[n]
        end
        local patch = #patch_lines > 0 and (table.concat(patch_lines, "\n") .. "\n") or ""
        FS.write_file(resolve_from(cwd or ".", paths[1]), msg)
        FS.write_file(resolve_from(cwd or ".", paths[2]), patch)

        local author, email = mail_author(headers.from)
        print("Author: " .. (author or ""))
        print("Email: " .. (email or ""))
        print("Subject: " .. clean_mail_subject(headers.subject, keep_subject, keep_non_patch_brackets))
        print("")
    end

return true
