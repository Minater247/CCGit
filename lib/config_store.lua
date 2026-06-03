local FS = loadModule("lib.fs")
local Util = loadModule("lib.util")

local Config = {}

function Config.write_default(git_dir, url)
    FS.write_file(Config.local_path(git_dir), ([[
[core]
	repositoryformatversion = 0
	filemode = false
	bare = false
[remote "origin"]
	url = %s
	fetch = +refs/heads/*:refs/remotes/origin/*
]]):format(url))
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

function Config.parse_entries(text)
    local entries = {}
    local section
    for _, line in ipairs(Util.split_lines(text or "")) do
        local header = line:match("^%[([^%]]+)%]")
        if header then
            local name, subsection = header:match('^(%S+)%s+"([^"]+)"$')
            section = name and (name .. "." .. subsection) or header
        else
            local key, value = line:match("^%s*([^=]+)%s=%s(.+)$")
            if section and key then
                key = key:gsub("%s+$", "")
                entries[#entries + 1] = { key = section .. "." .. key, value = value }
            end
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
    if git_dir then
        local local_value = Config.get_from_text(Config.read(git_dir), key)
        if local_value ~= nil then
            return local_value
        end
    end
    return Config.get_from_text(Config.read_global(), key)
end

function Config.set_path(path, key, value)
    local section, leaf = key:match("^(.*)%.([^.]+)$")
    if not section or not leaf then
        error("key does not contain a section: " .. tostring(key))
    end
    local section_name, subsection = section:match("^(%w+)%.(.+)$")
    local header = subsection and ('[' .. section_name .. ' "' .. subsection .. '"]') or ("[" .. section .. "]")
    local lines = Util.split_lines(Config.read_path(path))
    local out = {}
    local current
    local in_target = false
    local saw_section = false
    local replaced = false
    for _, line in ipairs(lines) do
        local line_header = line:match("^%[([^%]]+)%]")
        if line_header then
            if in_target and not replaced then
                out[#out + 1] = "\t" .. leaf .. " = " .. value
                replaced = true
            end
            local name, line_subsection = line_header:match('^(%S+)%s+"([^"]+)"$')
            current = name and (name .. "." .. line_subsection) or line_header
            in_target = current == section
            saw_section = saw_section or in_target
        end
        if in_target and line:match("^%s*" .. leaf:gsub("(%W)", "%%%1") .. "%s=") then
            out[#out + 1] = "\t" .. leaf .. " = " .. value
            replaced = true
        else
            out[#out + 1] = line
        end
    end
    if in_target and not replaced then
        out[#out + 1] = "\t" .. leaf .. " = " .. value
        replaced = true
    end
    if not saw_section then
        if #out > 0 and out[#out] ~= "" then
            out[#out + 1] = ""
        end
        out[#out + 1] = header
        out[#out + 1] = "\t" .. leaf .. " = " .. value
    end
    FS.write_file(path, table.concat(out, "\n") .. "\n")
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
