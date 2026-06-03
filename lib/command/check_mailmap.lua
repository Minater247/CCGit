local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local CheckMailmap = {}

local function parse_contact(text)
    local name, email = text:match("^%s*(.-)%s*<([^>]+)>%s*$")
    if email then
        name = name:gsub("^%s+", ""):gsub("%s+$", "")
        return name ~= "" and name or nil, email
    end
    email = text:match("^%s*<?([^%s<>@]+@[^%s<>]+)>?%s*$")
    if email then
        return nil, email
    end
    return text, nil
end

local function format_contact(name, email)
    if name and name ~= "" then
        return name .. " <" .. email .. ">"
    end
    return "<" .. email .. ">"
end

local function read_mailmap_file(path, maps)
    if not FS.exists(path) then
        return
    end
    for _, line in ipairs(Util.split_lines(FS.read_file(path))) do
        line = line:gsub("[ \t]+$", "")
        if line ~= "" and not line:match("^#") then
            local contacts = {}
            for name, email in line:gmatch("([^<>]*)<([^>]+)>") do
                contacts[#contacts + 1] = { name = name:gsub("^%s+", ""):gsub("%s+$", ""), email = email }
            end
            if #contacts >= 1 then
                local canonical = contacts[1]
                local source = contacts[#contacts]
                maps[source.email] = { name = canonical.name ~= "" and canonical.name or nil, email = canonical.email }
            end
        end
    end
end

function CheckMailmap.run(args, cwd)
    local repo = Path.require_repo(cwd or ".")
    local stdin = false
    local contacts = {}
    local map_files = { FS.path_join(repo, ".mailmap") }
    local i = 1
    while i <= #(args or {}) do
        local arg = args[i]
        if arg == "--stdin" then
            stdin = true
        elseif arg == "--mailmap-file" then
            map_files[#map_files + 1] = Path.resolve_from(cwd or repo, args[i + 1])
            i = i + 1
        elseif arg:match("^%-%-mailmap%-file=") then
            map_files[#map_files + 1] = Path.resolve_from(cwd or repo, arg:match("=(.+)$"))
        elseif arg == "--mailmap-blob" or arg:match("^%-%-mailmap%-blob=") then
            error("unsupported check-mailmap option: " .. arg)
        elseif arg:sub(1, 1) ~= "-" then
            contacts[#contacts + 1] = arg
        end
        i = i + 1
    end
    if stdin then
        local data = io.read("*a") or ""
        for line in data:gmatch("([^\n]+)") do
            contacts[#contacts + 1] = line:gsub("\r$", "")
        end
    end
    local maps = {}
    for _, path in ipairs(map_files) do
        read_mailmap_file(path, maps)
    end
    for _, contact in ipairs(contacts) do
        local name, email = parse_contact(contact)
        if email and maps[email] then
            print(format_contact(maps[email].name or name, maps[email].email))
        elseif email then
            print(format_contact(name, email))
        else
            print(contact)
        end
    end
end

function CheckMailmap.cli(argv, env)
    CheckMailmap.run(argv, env.cwd)
end

return CheckMailmap
