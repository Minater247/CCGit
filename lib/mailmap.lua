local ConfigStore = loadModule("lib.config_store")
local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local Mailmap = {}

local function trim(text)
    return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function Mailmap.new()
    return { by_email = {}, by_pair = {} }
end

function Mailmap.parse(text, map)
    map = map or Mailmap.new()
    for _, line in ipairs(Util.split_lines(text)) do
        if not line:match("^%s*#") then
            local found = {}
            for name, email in line:gmatch("([^<>]*)<([^<>]*)>") do
                found[#found + 1] = { name = trim(name), email = trim(email) }
            end
            if #found == 1 and found[1].email ~= "" then
                map.by_email[found[1].email:lower()] = {
                    name = found[1].name ~= "" and found[1].name or nil,
                    email = found[1].email,
                }
            elseif #found >= 2 and found[2].email ~= "" then
                local proper, commit = found[1], found[2]
                local value = {
                    name = proper.name ~= "" and proper.name or nil,
                    email = proper.email ~= "" and proper.email or nil,
                }
                if commit.name ~= "" then
                    map.by_pair[commit.email:lower() .. "\0" .. commit.name:lower()] = value
                else
                    map.by_email[commit.email:lower()] = value
                end
            end
        end
    end
    return map
end

function Mailmap.read_file(path, map)
    map = map or Mailmap.new()
    if path and FS.exists(path) then
        Mailmap.parse(FS.read_file(path), map)
    end
    return map
end

function Mailmap.load(repo, git_dir, extra)
    local map = Mailmap.new()
    if repo then
        Mailmap.read_file(FS.path_join(repo, ".mailmap"), map)
    end
    local configured = git_dir and ConfigStore.get(git_dir, "mailmap.file")
    if configured then
        Mailmap.read_file(Path.resolve_from(repo or ".", configured), map)
    end
    for _, path in ipairs(extra or {}) do
        Mailmap.read_file(path, map)
    end
    return map
end

function Mailmap.lookup(map, name, email)
    name = name or ""
    email = email or ""
    local key = email:lower()
    local entry = map.by_pair[key .. "\0" .. name:lower()] or map.by_email[key]
    if not entry then
        return name, email
    end
    return entry.name or name, entry.email or email
end

return Mailmap
