local Util = loadModule("lib.util")
local Progress = loadModule("lib.progress")

local bit = Util.bit
local band, bor, bxor, bnot = bit.band, bit.bor, bit.bxor, bit.bnot
local lshift, rshift = bit.lshift, bit.rshift
local MOD32 = 4294967296

local function u32(n)
    return n % MOD32
end

local function rol(x, n)
    return bor(lshift(x, n), rshift(x, 32 - n))
end

local function pack32(n)
    return string.char(rshift(n, 24), band(rshift(n, 16), 0xff), band(rshift(n, 8), 0xff), band(n, 0xff))
end

local M = {}

function M.binary(data)
    local ml = #data * 8
    data = data .. "\128"
    while (#data % 64) ~= 56 do
        data = data .. "\0"
    end
    local hi = math.floor(ml / MOD32)
    local lo = ml % MOD32
    data = data .. pack32(hi) .. pack32(lo)

    local h0, h1, h2, h3, h4 = 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0
    local w = {}

    for chunk = 1, #data, 64 do
        for i = 0, 15 do
            local j = chunk + i * 4
            w[i] = u32(lshift(Util.byte(data, j), 24) + lshift(Util.byte(data, j + 1), 16) + lshift(Util.byte(data, j + 2), 8) + Util.byte(data, j + 3))
        end
        for i = 16, 79 do
            w[i] = rol(bxor(bxor(w[i - 3], w[i - 8]), bxor(w[i - 14], w[i - 16])), 1)
        end

        local a, b, c, d, e = h0, h1, h2, h3, h4
        for i = 0, 79 do
            local f, k
            if i < 20 then
                f = bor(band(b, c), band(bnot(b), d))
                k = 0x5a827999
            elseif i < 40 then
                f = bxor(bxor(b, c), d)
                k = 0x6ed9eba1
            elseif i < 60 then
                f = bor(bor(band(b, c), band(b, d)), band(c, d))
                k = 0x8f1bbcdc
            else
                f = bxor(bxor(b, c), d)
                k = 0xca62c1d6
            end
            local temp = u32(rol(a, 5) + f + e + k + w[i])
            e, d, c, b, a = d, c, rol(b, 30), a, temp
        end
        h0, h1, h2, h3, h4 = u32(h0 + a), u32(h1 + b), u32(h2 + c), u32(h3 + d), u32(h4 + e)
        Progress.maybe(M)
    end
    return pack32(h0) .. pack32(h1) .. pack32(h2) .. pack32(h3) .. pack32(h4)
end

function M.hex(data)
    return Util.bin_to_hex(M.binary(data))
end

return M
