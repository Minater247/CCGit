local Util = loadModule("lib.util")

local Refs = loadModule("lib.refs")

local Protocol = {}

function Protocol.pkt_line(payload)
    return string.format("%04x", #payload + 4) .. payload
end

function Protocol.pkt_flush()
    return "0000"
end

function Protocol.parse_pkt_lines(data)
    local out = {}
    local pos = 1
    while pos <= #data do
        local len_hex = data:sub(pos, pos + 3)
        if #len_hex < 4 then
            break
        end
        local len = tonumber(len_hex, 16)
        if not len or (len ~= 0 and len < 4) then
            break
        end
        pos = pos + 4
        if len == 0 then
            out[#out + 1] = false
        else
            out[#out + 1] = data:sub(pos, pos + len - 5)
            pos = pos + len - 4
        end
    end
    return out
end

function Protocol.parse_info_refs(body)
    local refs = {}
    local head_ref
    local capabilities = ""
    for _, payload in ipairs(Protocol.parse_pkt_lines(body)) do
        if payload and payload:sub(1, 1) ~= "#" then
            local nul = payload:find("\0", 1, true)
            if nul then
                capabilities = payload:sub(nul + 1):gsub("[\r\n]+$", "")
                payload = payload:sub(1, nul - 1)
            end
            payload = payload:gsub("[\r\n]+$", "")
            local oid, ref = payload:match("^(%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x) (.+)$")
            if oid and ref and (ref == "HEAD" or Refs.valid_name(ref) or ref:match("%^{}$")) then
                refs[ref] = oid
            end
        end
    end
    for cap in capabilities:gmatch("%S+") do
        local target = cap:match("^symref=HEAD:(.+)$")
        if target and target:match("^refs/heads/") and Refs.valid_name(target) then
            head_ref = target
        end
    end
    return refs, head_ref
end

function Protocol.parse_sideband(body, progress)
    local pack = {}
    for _, payload in ipairs(Protocol.parse_pkt_lines(body)) do
        if payload and #payload > 0 then
            if payload:sub(1, 3) ~= "NAK" then
                local channel = Util.byte(payload, 1)
                local data = payload:sub(2)
                if channel == 1 then
                    pack[#pack + 1] = data
                elseif channel == 2 then
                    if progress then
                        progress:remote(data)
                    end
                elseif channel == 3 then
                    error(Util.trim_newline(data))
                end
            end
        end
    end
    return table.concat(pack)
end

function Protocol.default_transport()
    local function response_code(handle)
        if not handle then
            return nil
        end
        local ok, code = pcall(function()
            return handle.getResponseCode()
        end)
        if ok and code then
            return code
        end
    end

    local function read_and_close(handle)
        if not handle then
            return ""
        end
        local ok, data = pcall(function()
            return handle.readAll()
        end)
        local body = ""
        if ok and data then
            body = data
        end
        pcall(function()
            handle.close()
        end)
        return body
    end

    local function http_error(method, url, err, failed)
        local message = tostring(err or (method .. " failed: " .. url))
        local code = response_code(failed)
        if code and not message:find(tostring(code), 1, true) then
            message = method .. " " .. tostring(code) .. ": " .. message
        end
        local body = Util.trim_newline(read_and_close(failed))
        if body ~= "" and not message:find(body, 1, true) then
            message = message .. ": " .. body
        end
        error(message)
    end

    return {
        get = function(url, headers)
            local res, err, failed = http.get(url, headers, true)
            if not res then
                http_error("GET", url, err, failed)
            end
            return read_and_close(res)
        end,
        post = function(url, body, headers)
            local res, err, failed = http.post(url, body, headers, true)
            if not res then
                http_error("POST", url, err, failed)
            end
            return read_and_close(res)
        end,
    }
end

return Protocol
