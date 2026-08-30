local Util = {}
local string_byte = string.byte
local string_char = string.char
local table_concat = table.concat

local hex_byte = {}
for i = 0, 255 do
    hex_byte[i] = string.format("%02x", i)
end

function Util.make_bit()
    if bit32 then
        return {
            band = bit32.band,
            bor = bit32.bor,
            bxor = bit32.bxor,
            bxor3 = bit32.bxor,
            bxor4 = bit32.bxor,
            bnot = bit32.bnot,
            lshift = bit32.lshift,
            rshift = bit32.rshift,
            lrotate = bit32.lrotate,
        }
    end
    local ok, ops = pcall(function()
        return {
            band = assert(load("return function(a,b) return (a & b) & 0xffffffff end"))(),
            bor = assert(load("return function(a,b) return (a | b) & 0xffffffff end"))(),
            bxor = assert(load("return function(a,b) return (a ~ b) & 0xffffffff end"))(),
            bxor3 = assert(load("return function(a,b,c) return (a ~ b ~ c) & 0xffffffff end"))(),
            bxor4 = assert(load("return function(a,b,c,d) return (a ~ b ~ c ~ d) & 0xffffffff end"))(),
            bnot = assert(load("return function(a) return (~a) & 0xffffffff end"))(),
            lshift = assert(load("return function(a,b) return (a << b) & 0xffffffff end"))(),
            rshift = assert(load("return function(a,b) return (a & 0xffffffff) >> b end"))(),
            lrotate = assert(load("return function(a,b) b = b & 31; a = a & 0xffffffff; return ((a << b) | (a >> ((32 - b) & 31))) & 0xffffffff end"))(),
        }
    end)
    if ok then
        return ops
    end
    error("ccgit requires bit32 or Lua 5.3+ bitwise operators")
end

Util.bit = Util.make_bit()

function Util.byte(s, i)
    return string_byte(s, i, i) or 0
end

function Util.hex_to_bin(hex)
    local out = {}
    local n = 0
    for i = 1, #hex, 2 do
        n = n + 1
        out[n] = string_char(tonumber(hex:sub(i, i + 1), 16))
    end
    return table_concat(out)
end

function Util.bin_to_hex(bin)
    local out = {}
    for i = 1, #bin do
        out[i] = hex_byte[string_byte(bin, i)]
    end
    return table_concat(out)
end

function Util.base64(data)
    local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local out = {}
    local i = 1
    while i <= #data do
        local a = Util.byte(data, i)
        local b = Util.byte(data, i + 1)
        local c = Util.byte(data, i + 2)
        local n = a * 65536 + b * 256 + c
        local pad = (i + 1 > #data and 2) or (i + 2 > #data and 1) or 0
        out[#out + 1] = alphabet:sub(math.floor(n / 262144) % 64 + 1, math.floor(n / 262144) % 64 + 1)
        out[#out + 1] = alphabet:sub(math.floor(n / 4096) % 64 + 1, math.floor(n / 4096) % 64 + 1)
        out[#out + 1] = pad >= 2 and "=" or alphabet:sub(math.floor(n / 64) % 64 + 1, math.floor(n / 64) % 64 + 1)
        out[#out + 1] = pad >= 1 and "=" or alphabet:sub(n % 64 + 1, n % 64 + 1)
        i = i + 3
    end
    return table.concat(out)
end

function Util.trim_newline(s)
    return (s:gsub("[\r\n]+$", ""))
end

function Util.split_lines(s)
    local out = {}
    s = tostring(s or "")
    for line in (s .. "\n"):gmatch("(.-)\n") do
        out[#out + 1] = line:gsub("\r$", "")
    end
    return out
end

function Util.unix_time(value)
    if value ~= nil then
        return math.floor(tonumber(value) or 0)
    end
    return math.floor(os.epoch("utc") / 1000)
end

function Util.normalize_path(path)
    local absolute = tostring(path or ""):sub(1, 1) == "/"
    local parts = {}
    for part in tostring(path or ""):gsub("\\", "/"):gmatch("[^/]+") do
        if part == ".." then
            table.remove(parts)
        elseif part ~= "." and part ~= "" then
            parts[#parts + 1] = part
        end
    end
    local joined = table.concat(parts, "/")
    if absolute then
        return "/" .. joined
    end
    return joined
end

function Util.shell_quote(path)
    path = tostring(path or "")
    return "'" .. path:gsub("'", "'\\''") .. "'"
end

return Util
