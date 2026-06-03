local Util = loadModule("lib.util")
local Progress = loadModule("lib.progress")

local bit = Util.bit
local band, lshift, rshift = bit.band, bit.lshift, bit.rshift

local M = {}

local function adler32(data)
    local a, b = 1, 0
    for i = 1, #data do
        a = (a + Util.byte(data, i)) % 65521
        b = (b + a) % 65521
        Progress.maybe(M)
    end
    return (b * 65536 + a) % 4294967296
end

function M.store(data)
    local parts = { "\120\001" }
    local pos = 1
    while pos <= #data do
        local n = math.min(65535, #data - pos + 1)
        local final = (pos + n > #data) and 1 or 0
        local nn = 65535 - n
        parts[#parts + 1] = string.char(final, n % 256, math.floor(n / 256), nn % 256, math.floor(nn / 256))
        parts[#parts + 1] = data:sub(pos, pos + n - 1)
        pos = pos + n
        Progress.maybe(M)
    end
    if #data == 0 then
        parts[#parts + 1] = "\001\000\000\255\255"
    end
    local sum = adler32(data)
    parts[#parts + 1] = string.char(rshift(sum, 24), band(rshift(sum, 16), 0xff), band(rshift(sum, 8), 0xff), band(sum, 0xff))
    return table.concat(parts)
end

local BitReader = {}
BitReader.__index = BitReader

function BitReader.new(data, pos)
    return setmetatable({ data = data, pos = pos or 1, buf = 0, bits = 0 }, BitReader)
end

function BitReader:read_bits(n)
    local v, shift = 0, 0
    while n > 0 do
        if self.bits == 0 then
            self.buf = Util.byte(self.data, self.pos)
            self.pos = self.pos + 1
            self.bits = 8
        end
        local take = math.min(n, self.bits)
        local mask = lshift(1, take) - 1
        v = v + lshift(band(self.buf, mask), shift)
        self.buf = rshift(self.buf, take)
        self.bits = self.bits - take
        shift = shift + take
        n = n - take
    end
    return v
end

function BitReader:align_byte()
    self.buf = 0
    self.bits = 0
end

local function reverse_bits(code, len)
    local out = 0
    for _ = 1, len do
        out = lshift(out, 1) + band(code, 1)
        code = rshift(code, 1)
    end
    return out
end

local function build_huffman(lengths)
    local max_bits = 0
    local bl_count = {}
    for i = 1, #lengths do
        local len = lengths[i]
        if len > 0 then
            bl_count[len] = (bl_count[len] or 0) + 1
            if len > max_bits then
                max_bits = len
            end
        end
    end
    local code = 0
    local next_code = {}
    for bits_len = 1, max_bits do
        code = lshift(code + (bl_count[bits_len - 1] or 0), 1)
        next_code[bits_len] = code
    end
    local maps = {}
    for symbol = 0, #lengths - 1 do
        local len = lengths[symbol + 1]
        if len > 0 then
            local c = next_code[len]
            next_code[len] = c + 1
            maps[len] = maps[len] or {}
            maps[len][reverse_bits(c, len)] = symbol
        end
    end
    return { maps = maps, max_bits = max_bits }
end

local function decode_symbol(br, huff)
    local code = 0
    for len = 1, huff.max_bits do
        code = code + lshift(br:read_bits(1), len - 1)
        local m = huff.maps[len]
        local sym = m and m[code]
        if sym then
            return sym
        end
    end
    error("invalid deflate huffman code")
end

local fixed_litlen
local fixed_dist

local function fixed_tables()
    if fixed_litlen then
        return fixed_litlen, fixed_dist
    end
    local lengths = {}
    for i = 0, 143 do lengths[i + 1] = 8 end
    for i = 144, 255 do lengths[i + 1] = 9 end
    for i = 256, 279 do lengths[i + 1] = 7 end
    for i = 280, 287 do lengths[i + 1] = 8 end
    local d = {}
    for i = 1, 32 do d[i] = 5 end
    fixed_litlen = build_huffman(lengths)
    fixed_dist = build_huffman(d)
    return fixed_litlen, fixed_dist
end

local length_base = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 }
local length_extra = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
local dist_base = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 }
local dist_extra = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }

local function dynamic_tables(br)
    local hlit = br:read_bits(5) + 257
    local hdist = br:read_bits(5) + 1
    local hclen = br:read_bits(4) + 4
    local order = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }
    local clen = {}
    for i = 1, 19 do clen[i] = 0 end
    for i = 1, hclen do
        clen[order[i] + 1] = br:read_bits(3)
    end
    local chuff = build_huffman(clen)
    local lengths = {}
    while #lengths < hlit + hdist do
        local sym = decode_symbol(br, chuff)
        if sym <= 15 then
            lengths[#lengths + 1] = sym
        elseif sym == 16 then
            local repeat_count = br:read_bits(2) + 3
            local prev = lengths[#lengths]
            for _ = 1, repeat_count do lengths[#lengths + 1] = prev end
        elseif sym == 17 then
            local repeat_count = br:read_bits(3) + 3
            for _ = 1, repeat_count do lengths[#lengths + 1] = 0 end
        elseif sym == 18 then
            local repeat_count = br:read_bits(7) + 11
            for _ = 1, repeat_count do lengths[#lengths + 1] = 0 end
        end
    end
    local lit, dist = {}, {}
    for i = 1, hlit do lit[i] = lengths[i] end
    for i = 1, hdist do dist[i] = lengths[hlit + i] end
    return build_huffman(lit), build_huffman(dist)
end

local function inflate_codes(br, litlen, dist, out)
    local op_count = 0
    while true do
        local sym = decode_symbol(br, litlen)
        if sym < 256 then
            out[#out + 1] = string.char(sym)
        elseif sym == 256 then
            return
        else
            local idx = sym - 256
            local len = length_base[idx] + br:read_bits(length_extra[idx])
            local dsym = decode_symbol(br, dist) + 1
            local distance = dist_base[dsym] + br:read_bits(dist_extra[dsym])
            local start = #out - distance + 1
            for i = 0, len - 1 do
                out[#out + 1] = out[start + i]
            end
        end
        op_count = op_count + 1
        if op_count >= 2048 then
            op_count = 0
            Progress.maybe(M, 4096)
        end
    end
end

function M.inflate(data, pos)
    local original_pos = pos or 1
    pos = original_pos
    local cmf = Util.byte(data, pos)
    if band(cmf, 15) ~= 8 then
        error("unsupported zlib compression method")
    end
    pos = pos + 2
    local br = BitReader.new(data, pos)
    local out = {}
    local final = false
    repeat
        final = br:read_bits(1) == 1
        local btype = br:read_bits(2)
        if btype == 0 then
            br:align_byte()
            local len = Util.byte(data, br.pos) + Util.byte(data, br.pos + 1) * 256
            br.pos = br.pos + 4
            out[#out + 1] = data:sub(br.pos, br.pos + len - 1)
            br.pos = br.pos + len
        elseif btype == 1 then
            local litlen, dist = fixed_tables()
            inflate_codes(br, litlen, dist, out)
        elseif btype == 2 then
            local litlen, dist = dynamic_tables(br)
            inflate_codes(br, litlen, dist, out)
        else
            error("reserved deflate block type")
        end
        Progress.maybe(M)
    until final
    br:align_byte()
    return table.concat(out), br.pos + 4 - original_pos
end

return M
