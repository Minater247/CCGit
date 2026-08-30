local Util = loadModule("lib.util", { immediate = true })
local Progress = loadModule("lib.progress", { immediate = true })

local bit = Util.bit
local band, bor, bxor = bit.band, bit.bor, bit.bxor
local bxor3, bxor4 = bit.bxor3, bit.bxor4
local lshift, rshift = bit.lshift, bit.rshift
local rol = bit.lrotate or function(x, n)
    return bor(lshift(x, n), rshift(x, 32 - n))
end
local unpack32 = assert(string.unpack, "ccgit sha1 requires string.unpack")
local pack = assert(string.pack, "ccgit sha1 requires string.pack")
local char = string.char
local rep = string.rep
local floor = math.floor
local MOD32 = 4294967296
local HASH_BATCH_BYTES = 65536
local DIGEST_FMT = ">I4I4I4I4I4"

local function pack32(n)
    return char(rshift(n, 24), band(rshift(n, 16), 0xff), band(rshift(n, 8), 0xff), band(n, 0xff))
end

local M = {}

local function build_blocks_compressor()
    local loader = loadstring or load
    assert(loader, "ccgit sha1 requires load or loadstring")
    local unpack_fmt = ">I4I4I4I4I4I4I4I4I4I4I4I4I4I4I4I4"

    local lines = {
        "local unpack32, rol, bxor, bxor3, bxor4, band, bor, MOD32, unpack_fmt = ...",
        "return function(data, chunk, stop, h0, h1, h2, h3, h4)",
        "while chunk <= stop do",
        "local w0,w1,w2,w3,w4,w5,w6,w7,w8,w9,w10,w11,w12,w13,w14,w15 = unpack32(unpack_fmt, data, chunk)",
    }
    lines[#lines + 1] = "local a, b, c, d, e = h0, h1, h2, h3, h4"
    lines[#lines + 1] = "local xw"
    local vars = { "a", "b", "c", "d", "e" }
    for i = 0, 79 do
        local w = "w" .. tostring(i)
        if i >= 16 then
            local slot = i % 16
            w = "w" .. tostring(slot)
            lines[#lines + 1] = string.format("xw = bxor4(w%d, w%d, w%d, %s)", (i - 3) % 16, (i - 8) % 16, (i - 14) % 16, w)
            lines[#lines + 1] = string.format("%s = xw + xw; if xw >= 2147483648 then %s = %s - 4294967295 end", w, w, w)
        end
        local v = vars[((0 - i) % 5) + 1]
        local wv = vars[((1 - i) % 5) + 1]
        local x = vars[((2 - i) % 5) + 1]
        local y = vars[((3 - i) % 5) + 1]
        local z = vars[((4 - i) % 5) + 1]
        local f, k
        if i <= 19 then
            f, k = ("bxor(%s, band(%s, bxor(%s, %s)))"):format(y, wv, x, y), "0x5a827999"
        elseif i <= 39 then
            f, k = ("bxor3(%s, %s, %s)"):format(wv, x, y), "0x6ed9eba1"
        elseif i <= 59 then
            f, k = ("band(%s, %s) + band(%s, bxor(%s, %s))"):format(wv, x, y, wv, x), "0x8f1bbcdc"
        else
            f, k = ("bxor3(%s, %s, %s)"):format(wv, x, y), "0xca62c1d6"
        end
        lines[#lines + 1] = string.format("%s = %s + rol(%s, 5) + %s + %s + %s", z, z, v, f, k, w)
        lines[#lines + 1] = string.format("%s = rol(%s, 30)", wv, wv)
    end
    lines[#lines + 1] = "h0, h1, h2, h3, h4 = (h0 + a) % MOD32, (h1 + b) % MOD32, (h2 + c) % MOD32, (h3 + d) % MOD32, (h4 + e) % MOD32"
    lines[#lines + 1] = "chunk = chunk + 64"
    lines[#lines + 1] = "end"
    lines[#lines + 1] = "return h0, h1, h2, h3, h4"
    lines[#lines + 1] = "end"

    local chunk, err = loader(table.concat(lines, "\n"))
    assert(chunk, err)
    return chunk(unpack32, rol, bxor, bxor3, bxor4, band, bor, MOD32, unpack_fmt)
end

local process_blocks = build_blocks_compressor()

local function process_range(data, first, last, h0, h1, h2, h3, h4)
    local chunk = first
    while chunk <= last do
        local stop = chunk + HASH_BATCH_BYTES - 64
        if stop > last then
            stop = last
        end
        h0, h1, h2, h3, h4 = process_blocks(data, chunk, stop, h0, h1, h2, h3, h4)
        Progress.maybe(M, (stop - chunk) / 64 + 1)
        chunk = stop + 64
    end
    return h0, h1, h2, h3, h4
end

function M.binary(data)
    local len = #data
    local ml = len * 8
    local hi = floor(ml / MOD32)
    local lo = ml % MOD32

    local h0, h1, h2, h3, h4 = 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0
    local full_len = len - (len % 64)
    if full_len > 0 then
        h0, h1, h2, h3, h4 = process_range(data, 1, full_len - 63, h0, h1, h2, h3, h4)
    end

    local tail_len = len - full_len
    local pad_len = (56 - ((tail_len + 1) % 64)) % 64
    local tail = data:sub(full_len + 1) .. "\128" .. rep("\0", pad_len) .. pack32(hi) .. pack32(lo)
    h0, h1, h2, h3, h4 = process_blocks(tail, 1, #tail - 63, h0, h1, h2, h3, h4)

    return pack(DIGEST_FMT, h0, h1, h2, h3, h4)
end

function M.object_binary(kind, content)
    local prefix = kind .. " " .. tostring(#content) .. "\0"
    local prefix_len = #prefix
    assert(prefix_len < 64, "git object header too large")

    local len = prefix_len + #content
    local ml = len * 8
    local hi = floor(ml / MOD32)
    local lo = ml % MOD32

    local h0, h1, h2, h3, h4 = 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0
    local pos = 1
    local content_len = #content
    local need = 64 - prefix_len

    if content_len >= need then
        h0, h1, h2, h3, h4 = process_blocks(prefix .. content:sub(1, need), 1, 1, h0, h1, h2, h3, h4)
        pos = need + 1
        local full_end = content_len - ((content_len - pos + 1) % 64) - 63
        if full_end >= pos then
            h0, h1, h2, h3, h4 = process_range(content, pos, full_end, h0, h1, h2, h3, h4)
            pos = full_end + 64
        end
        prefix = ""
    end

    local tail = prefix .. content:sub(pos)
    local pad_len = (56 - ((#tail + 1) % 64)) % 64
    tail = tail .. "\128" .. rep("\0", pad_len) .. pack32(hi) .. pack32(lo)
    h0, h1, h2, h3, h4 = process_blocks(tail, 1, #tail - 63, h0, h1, h2, h3, h4)

    return pack(DIGEST_FMT, h0, h1, h2, h3, h4)
end

function M.object_hex(kind, content)
    return Util.bin_to_hex(M.object_binary(kind, content))
end

function M.hex(data)
    return Util.bin_to_hex(M.binary(data))
end

return M
