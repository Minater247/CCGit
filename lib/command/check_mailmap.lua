local FS = loadModule("lib.fs")
local Mailmap = loadModule("lib.mailmap")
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

function CheckMailmap.run(args, cwd)
    local repo = Path.require_repo(cwd)
    local stdin = false
    local contacts = {}
    local map_files = { FS.path_join(repo, ".mailmap") }
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "--stdin" then
            stdin = true
        elseif arg == "--mailmap-file" then
            map_files[#map_files + 1] = Path.resolve_from(cwd, args[i + 1])
            i = i + 1
        elseif arg:match("^%-%-mailmap%-file=") then
            map_files[#map_files + 1] = Path.resolve_from(cwd, arg:match("=(.+)$"))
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
    local maps = Mailmap.new()
    for _, path in ipairs(map_files) do
        Mailmap.read_file(path, maps)
    end
    for _, contact in ipairs(contacts) do
        local name, email = parse_contact(contact)
        if email then
            local mapped_name, mapped_email = Mailmap.lookup(maps, name or "", email)
            print(format_contact(mapped_name ~= "" and mapped_name or name, mapped_email))
        else
            print(contact)
        end
    end
end

function CheckMailmap.cli(argv, env)
    CheckMailmap.run(argv, env.cwd)
end

return CheckMailmap
