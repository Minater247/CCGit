local FS = loadModule("lib.fs")
local Util = loadModule("lib.util")

local Credential = {}

local function store_path()
    if _G.CCGIT_CREDENTIAL_STORE then
        return _G.CCGIT_CREDENTIAL_STORE
    end
    return shell.resolve("/.git-credentials")
end

local function url_decode(text)
    text = tostring(text or "")
    return (text:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

local function url_encode(text)
    text = tostring(text or "")
    return (text:gsub("([^%w%-%._~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

local function parse_url(url)
    local protocol, rest = tostring(url or ""):match("^(https?)://(.+)$")
    if not protocol then
        return nil
    end
    local authority, path = rest:match("^([^/]*)(/.*)$")
    authority = authority or rest
    path = path or ""
    local userinfo, host = authority:match("^([^@]+)@(.+)$")
    local username, password
    if userinfo then
        username, password = userinfo:match("^([^:]*):(.*)$")
        username = url_decode(username or userinfo)
        password = password and url_decode(password) or nil
    else
        host = authority
    end
    return {
        protocol = protocol,
        host = host,
        path = path,
        username = username,
        password = password,
    }
end

local function credential_url(entry)
    local userinfo = ""
    if entry.username and entry.username ~= "" then
        userinfo = url_encode(entry.username)
        if entry.password then
            userinfo = userinfo .. ":" .. url_encode(entry.password)
        end
        userinfo = userinfo .. "@"
    end
    return tostring(entry.protocol or "https") .. "://" .. userinfo .. tostring(entry.host or "") .. tostring(entry.path or "")
end

local function credential_key(entry)
    return tostring(entry.protocol or "") .. "://" .. tostring(entry.host or "") .. tostring(entry.path or "")
end

local function normalize_path_value(path)
    path = tostring(path or "")
    if path ~= "" and path:sub(1, 1) ~= "/" then
        return "/" .. path
    end
    return path
end

local function paths_match(request_path, stored_path)
    if request_path == "" or stored_path == "" or request_path == stored_path then
        return true
    end
    return request_path .. ".git" == stored_path or request_path == stored_path .. ".git"
end

local function parse_input(data)
    local entry = {}
    for _, line in ipairs(Util.split_lines(data)) do
        if line == "" then
            break
        end
        local key, value = line:match("^([^=]+)=(.*)$")
        if key then
            entry[key] = value
        end
    end
    return entry
end

local function read_store()
    local path = store_path()
    local rows = {}
    if not FS.exists(path) then
        return rows
    end
    for _, line in ipairs(Util.split_lines(FS.read_file(path))) do
        if line ~= "" then
            local parsed = parse_url(line)
            if parsed then
                rows[#rows + 1] = parsed
            end
        end
    end
    return rows
end

local function write_store(rows)
    local out = {}
    for _, row in ipairs(rows) do
        out[#out + 1] = credential_url(row)
    end
    FS.write_file(store_path(), table.concat(out, "\n") .. (#out > 0 and "\n" or ""))
end

local function lookup(entry)
    local path = normalize_path_value(entry.path)
    for _, row in ipairs(read_store()) do
        if row.protocol == entry.protocol and row.host == entry.host then
            if paths_match(path, row.path or "") then
                return row
            end
        end
    end
end

local function fill(entry)
    local row = lookup(entry)
    if not row then
        return
    end
    local out = {
        "protocol=" .. row.protocol,
        "host=" .. row.host,
    }
    if row.path and row.path ~= "" then
        out[#out + 1] = "path=" .. row.path:gsub("^/", "")
    end
    if row.username then
        out[#out + 1] = "username=" .. row.username
    end
    if row.password then
        out[#out + 1] = "password=" .. row.password
    end
    io.write(table.concat(out, "\n") .. "\n\n")
    return row
end

local function approve(entry)
    if not entry.protocol or not entry.host or not entry.username or not entry.password then
        return
    end
    entry.path = normalize_path_value(entry.path)
    local rows = read_store()
    local key = credential_key(entry)
    local out = {}
    for _, row in ipairs(rows) do
        if credential_key(row) ~= key then
            out[#out + 1] = row
        end
    end
    out[#out + 1] = entry
    write_store(out)
end

local function reject(entry)
    local rows = read_store()
    local out = {}
    local path = normalize_path_value(entry.path)
    for _, row in ipairs(rows) do
        local same = row.protocol == entry.protocol and row.host == entry.host
            and (path == "" or row.path == path)
        if not same then
            out[#out + 1] = row
        end
    end
    write_store(out)
end

function Credential.command(args)
    local action = args and args[1]
    local input = io.read("*a") or ""
    local entry = parse_input(input)
    if action == "fill" then
        fill(entry)
    elseif action == "approve" then
        approve(entry)
    elseif action == "reject" then
        reject(entry)
    else
        error("usage: git credential (fill|approve|reject)")
    end
end

function Credential.auth_for_url(url)
    local parsed = parse_url(url)
    if not parsed then
        return url, {}
    end
    local sanitized = parsed.protocol .. "://" .. parsed.host .. parsed.path
    local username = parsed.username
    local password = parsed.password
    if not (username and password) then
        local matched = lookup({
            protocol = parsed.protocol,
            host = parsed.host,
            path = parsed.path,
        })
        if matched then
            username = matched.username
            password = matched.password
        end
    end
    local headers = {}
    if username and password then
        headers.Authorization = "Basic " .. Util.base64(username .. ":" .. password)
    end
    return sanitized, headers
end

return Credential
