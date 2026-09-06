local FS = loadModule("lib.fs")
local Util = loadModule("lib.util")

local Config = {}

function Config.parse_parameter(parameter)
    parameter = tostring(parameter or "")
    local key, value = parameter:match("^([^=]+)=(.*)$")
    if not key then
        key, value = parameter, "true"
    end
    local section = key:match("^([^.]+)%.")
    local leaf = key:match("%.([^.]+)$")
    if not section or not leaf or not section:match("^[%a][%w-]*$") or not leaf:match("^[%a][%w-]*$")
        or key:find("[\r\n%z]")
    then
        error("error: bogus config parameter: " .. parameter, 0)
    end
    return key, value
end

function Config.write_default(git_dir, url, remote, parameters)
    remote = remote or "origin"
    local path = Config.local_path(git_dir)
    FS.write_file(path, [[
[core]
	repositoryformatversion = 0
	filemode = false
	bare = false
    ]])
    for _, parameter in ipairs(parameters or {}) do
        local key, value = Config.parse_parameter(parameter)
        Config.set_path(path, key, value, { append = true })
    end
    Config.set_path(path, "remote." .. remote .. ".url", url, {})
    Config.set_path(path, "remote." .. remote .. ".fetch", "+refs/heads/*:refs/remotes/" .. remote .. "/*", {})
end

function Config.local_path(git_dir)
    return FS.path_join(git_dir, "config")
end

function Config.read(git_dir)
    return Config.read_path(Config.local_path(git_dir))
end

function Config.read_path(path)
    if not FS.exists(path) then
        return ""
    end
    return FS.read_file(path)
end

function Config.global_path()
    return _G.CCGIT_CONFIG_GLOBAL or shell.resolve("/.gitconfig")
end

function Config.read_global()
    return Config.read_path(Config.global_path())
end

local function parse_header(header)
    local name, subsection = header:match('^(%S+)%s+"([^"]+)"$')
    return name and (name .. "." .. subsection) or header
end

function Config.parse_entries(text, source, scope)
    local entries = {}
    local section
    for _, line in ipairs(Util.split_lines(text or "")) do
        local header = line:match("^%[([^%]]+)%]")
        if header then
            section = parse_header(header)
        else
            local key, value = line:match("^%s*([^=]+)%s=%s(.+)$")
            if section and key then
                key = key:gsub("%s+$", "")
                entries[#entries + 1] = {
                    key = section .. "." .. key,
                    section = section,
                    leaf = key,
                    value = value,
                    source = source,
                    scope = scope,
                }
            end
        end
    end
    return entries
end

local function path_dir(path)
    return (path:gsub("/+$", ""):match("^(.*)/[^/]+$")) or "."
end

local function config_path(path, base_dir)
    path = tostring(path or "")
    if path:sub(1, 1) == "/" then
        return path
    end
    if path:sub(1, 2) == "~/" then
        return shell.resolve("/") .. path:sub(2)
    end
    return FS.path_join(base_dir or ".", path)
end

function Config.read_entries_path(path, scope, includes, seen)
    seen = seen or {}
    if seen[path] then
        return {}
    end
    seen[path] = true
    local entries = {}
    for _, entry in ipairs(Config.parse_entries(Config.read_path(path), path, scope)) do
        if includes and entry.key == "include.path" then
            local include_path = config_path(entry.value, path_dir(path))
            for _, included in ipairs(Config.read_entries_path(include_path, scope, true, seen)) do
                entries[#entries + 1] = included
            end
        else
            entries[#entries + 1] = entry
        end
    end
    return entries
end

function Config.entries(git_dir, opts)
    local entries = {}
    local function append(path, scope)
        for _, entry in ipairs(Config.read_entries_path(path, scope, opts.includes ~= false)) do
            entries[#entries + 1] = entry
        end
    end
    if opts.file then
        append(opts.file, "command")
    else
        if opts.scope == "global" or not opts.scope then
            append(Config.global_path(), "global")
        end
        if git_dir and (opts.scope == "local" or not opts.scope) then
            append(Config.local_path(git_dir), "local")
        end
    end
    return entries
end

function Config.get_from_text(text, key)
    local value
    for _, entry in ipairs(Config.parse_entries(text)) do
        if entry.key == key then
            value = entry.value
        end
    end
    return value
end

function Config.get(git_dir, key)
    local value
    for _, entry in ipairs(Config.entries(git_dir, {})) do
        if entry.key == key then
            value = entry.value
        end
    end
    return value
end

function Config.get_all(git_dir, key)
    local values = {}
    for _, entry in ipairs(Config.entries(git_dir, {})) do
        if entry.key == key then
            values[#values + 1] = entry.value
        end
    end
    return values
end

local function section_header(section)
    local section_name, subsection = section:match("^(%w+)%.(.+)$")
    return subsection and ('[' .. section_name .. ' "' .. subsection .. '"]') or ("[" .. section .. "]")
end

local function value_matches(value, pattern, fixed)
    if pattern == nil then
        return true
    end
    if fixed then
        return value == pattern
    end
    if pattern:match("^[+*?]") then
        error("error: invalid pattern: " .. pattern, 0)
    end
    return value:match(pattern) ~= nil
end

local function write_entries(path, entries)
    local grouped = {}
    local order = {}
    for _, entry in ipairs(entries) do
        if not grouped[entry.section] then
            grouped[entry.section] = {}
            order[#order + 1] = entry.section
        end
        grouped[entry.section][#grouped[entry.section] + 1] = entry
    end
    local out = {}
    for _, section in ipairs(order) do
        if #out > 0 then
            out[#out + 1] = ""
        end
        out[#out + 1] = section_header(section)
        for _, entry in ipairs(grouped[section]) do
            out[#out + 1] = "\t" .. entry.leaf .. " = " .. entry.value
        end
    end
    FS.write_file(path, (#out > 0 and table.concat(out, "\n") .. "\n" or ""))
end

function Config.set_path(path, key, value, opts)
    local section, leaf = key:match("^(.*)%.([^.]+)$")
    if not section or not leaf then
        error("key does not contain a section: " .. tostring(key))
    end
    local entries = Config.parse_entries(Config.read_path(path))
    if opts.append then
        entries[#entries + 1] = { key = key, section = section, leaf = leaf, value = value }
        write_entries(path, entries)
        return
    end
    local replaced = false
    local out = {}
    for _, entry in ipairs(entries) do
        if entry.key == key and (opts.all or not replaced) and value_matches(entry.value, opts.value_pattern, opts.fixed_value) then
            out[#out + 1] = { key = key, section = section, leaf = leaf, value = value }
            replaced = true
        else
            out[#out + 1] = entry
        end
    end
    if not replaced then
        out[#out + 1] = { key = key, section = section, leaf = leaf, value = value }
    end
    write_entries(path, out)
end

function Config.unset_path(path, key, opts)
    local entries = Config.parse_entries(Config.read_path(path))
    local out = {}
    local removed = 0
    for _, entry in ipairs(entries) do
        if entry.key == key and (opts.all or removed == 0) and value_matches(entry.value, opts.value_pattern, opts.fixed_value) then
            removed = removed + 1
        else
            out[#out + 1] = entry
        end
    end
    if removed == 0 then
        error("fatal: no such section or key: " .. key, 0)
    end
    write_entries(path, out)
end

function Config.rename_section_path(path, old_name, new_name)
    local entries = Config.parse_entries(Config.read_path(path))
    local changed = false
    for _, entry in ipairs(entries) do
        if entry.section == old_name then
            entry.section = new_name
            entry.key = new_name .. "." .. entry.leaf
            changed = true
        end
    end
    if not changed then
        error("fatal: no such section: " .. old_name, 0)
    end
    write_entries(path, entries)
end

function Config.remove_section_path(path, name)
    local entries = Config.parse_entries(Config.read_path(path))
    local out = {}
    local removed = false
    for _, entry in ipairs(entries) do
        if entry.section == name then
            removed = true
        else
            out[#out + 1] = entry
        end
    end
    if not removed then
        error("fatal: no such section: " .. name, 0)
    end
    write_entries(path, out)
end

function Config.identity(git_dir)
    local name = Config.get(git_dir, "user.name")
    local email = Config.get(git_dir, "user.email")
    if not name or not email then
        return nil
    end
    return { name = name, email = email }
end

function Config.require_identity(git_dir)
    local identity = Config.identity(git_dir)
    if not identity then
        error(Config.identity_error(), 0)
    end
    return identity
end

function Config.reflog_identity(git_dir)
    return Config.identity(git_dir) or { name = "unknown", email = "unknown@localhost" }
end

function Config.identity_error()
    return table.concat({
        "Author identity unknown",
        "",
        "*** Please tell me who you are.",
        "",
        "Run",
        "",
        '  git config --global user.email "you@example.com"',
        '  git config --global user.name "Your Name"',
        "",
        "to set your account's default identity.",
        "Omit --global to set the identity only in this repository.",
        "",
        "fatal: unable to auto-detect email address",
    }, "\n")
end

function Config.remote_url(git_dir, name)
    name = name or "origin"
    local current
    for _, line in ipairs(Util.split_lines(Config.read(git_dir))) do
        local remote = line:match('^%[remote "([^"]+)"%]')
        if remote then
            current = remote
        elseif current == name then
            local url = line:match("^%s*url = (.+)$")
            if url then
                return url
            end
        end
    end
end

function Config.set_remote(git_dir, name, url)
    local config = Config.read(git_dir)
    local lines = Util.split_lines(config)
    local out = {}
    local current
    local replaced = false
    for _, line in ipairs(lines) do
        local remote = line:match('^%[remote "([^"]+)"%]')
        if remote then
            current = remote
        end
        if current == name and line:match("^%s*url = ") then
            out[#out + 1] = "\turl = " .. url
            replaced = true
        else
            out[#out + 1] = line
        end
    end
    if not replaced then
        if #out > 0 and out[#out] ~= "" then
            out[#out + 1] = ""
        end
        out[#out + 1] = '[remote "' .. name .. '"]'
        out[#out + 1] = "\turl = " .. url
        out[#out + 1] = "\tfetch = +refs/heads/*:refs/remotes/" .. name .. "/*"
    end
    FS.write_file(FS.path_join(git_dir, "config"), table.concat(out, "\n") .. "\n")
end

function Config.remove_remote(git_dir, name)
    local out = {}
    local current
    local skipping = false
    for _, line in ipairs(Util.split_lines(Config.read(git_dir))) do
        local remote = line:match('^%[remote "([^"]+)"%]')
        if remote then
            current = remote
            skipping = current == name
        elseif line:match("^%[") then
            current = nil
            skipping = false
        end
        if not skipping then
            out[#out + 1] = line
        end
    end
    FS.write_file(FS.path_join(git_dir, "config"), table.concat(out, "\n") .. "\n")
end

function Config.branch_set(git_dir, branch, key, value)
    local config = Config.read(git_dir)
    local lines = Util.split_lines(config)
    local section = 'branch "' .. branch .. '"'
    local out = {}
    local current
    local in_target = false
    local saw_section = false
    local replaced = false
    for _, line in ipairs(lines) do
        local simple = line:match("^%[([^%]]+)%]")
        if simple then
            if in_target and not replaced then
                out[#out + 1] = "\t" .. key .. " = " .. value
                replaced = true
            end
            current = simple
            in_target = current == section
            saw_section = saw_section or in_target
        end
        if in_target and line:match("^%s*" .. key:gsub("(%W)", "%%%1") .. "%s=") then
            out[#out + 1] = "\t" .. key .. " = " .. value
            replaced = true
        else
            out[#out + 1] = line
        end
    end
    if in_target and not replaced then
        out[#out + 1] = "\t" .. key .. " = " .. value
        replaced = true
    end
    if not saw_section then
        if #out > 0 and out[#out] ~= "" then
            out[#out + 1] = ""
        end
        out[#out + 1] = "[" .. section .. "]"
        out[#out + 1] = "\t" .. key .. " = " .. value
    end
    FS.write_file(FS.path_join(git_dir, "config"), table.concat(out, "\n") .. "\n")
end

function Config.branch_get(git_dir, branch, key)
    local section = 'branch "' .. branch .. '"'
    local current
    for _, line in ipairs(Util.split_lines(Config.read(git_dir))) do
        local simple = line:match("^%[([^%]]+)%]")
        if simple then
            current = simple
        elseif current == section then
            local value = line:match("^%s*" .. key:gsub("(%W)", "%%%1") .. "%s=%s*(.+)$")
            if value then
                return value
            end
        end
    end
end

function Config.branch_unset_upstream(git_dir, branch)
    local lines = Util.split_lines(Config.read(git_dir))
    local section = 'branch "' .. branch .. '"'
    local out = {}
    local in_target = false
    for _, line in ipairs(lines) do
        local simple = line:match("^%[([^%]]+)%]")
        if simple then
            in_target = simple == section
        end
        if not (in_target and (line:match("^%s*remote%s=") or line:match("^%s*merge%s="))) then
            out[#out + 1] = line
        end
    end
    FS.write_file(FS.path_join(git_dir, "config"), table.concat(out, "\n") .. "\n")
end

return Config
