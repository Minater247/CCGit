local Util = loadModule("lib.util", { immediate = true })
local Progress = loadModule("lib.progress", { immediate = true })

local bit = Util.bit
local band, lshift, rshift = bit.band, bit.lshift, bit.rshift
local byte = string.byte
local char = string.char
local concat = table.concat
local min = math.min
local floor = math.floor

local M = {}
local LOOKUP_BITS = 12
local byte_char = {}
for i = 0, 255 do
    byte_char[i] = char(i)
end
local bit_mask = {}
for i = 0, 15 do
    bit_mask[i] = lshift(1, i) - 1
end

local function adler32(data)
    local a, b = 1, 0
    for i = 1, #data do
        a = (a + (byte(data, i) or 0)) % 65521
        b = (b + a) % 65521
        Progress.maybe(M)
    end
    return (b * 65536 + a) % 4294967296
end

function M.store(data)
    local parts = { "\120\001" }
    local pos = 1
    while pos <= #data do
        local n = min(65535, #data - pos + 1)
        local final = (pos + n > #data) and 1 or 0
        local nn = 65535 - n
        parts[#parts + 1] = char(final, n % 256, floor(n / 256), nn % 256, floor(nn / 256))
        parts[#parts + 1] = data:sub(pos, pos + n - 1)
        pos = pos + n
        Progress.maybe(M)
    end
    if #data == 0 then
        parts[#parts + 1] = "\001\000\000\255\255"
    end
    local sum = adler32(data)
    parts[#parts + 1] = char(rshift(sum, 24), band(rshift(sum, 16), 0xff), band(rshift(sum, 8), 0xff), band(sum, 0xff))
    return concat(parts)
end

local BitReader = {}
BitReader.__index = BitReader

function BitReader.new(data, pos)
    pos = pos or 1
    return setmetatable({ data = data, start = pos, pos = pos, buf = 0, bits = 0, consumed_bits = 0 }, BitReader)
end

function BitReader:ensure_bits(n)
    while self.bits < n do
        self.buf = self.buf + lshift(byte(self.data, self.pos) or 0, self.bits)
        self.pos = self.pos + 1
        self.bits = self.bits + 8
    end
end

function BitReader:peek_bits(n)
    self:ensure_bits(n)
    return band(self.buf, lshift(1, n) - 1)
end

function BitReader:drop_bits(n)
    self.buf = rshift(self.buf, n)
    self.bits = self.bits - n
    self.consumed_bits = self.consumed_bits + n
end

function BitReader:read_bits(n)
    while self.bits < n do
        self.buf = self.buf + lshift(byte(self.data, self.pos) or 0, self.bits)
        self.pos = self.pos + 1
        self.bits = self.bits + 8
    end
    local v = band(self.buf, lshift(1, n) - 1)
    self.buf = rshift(self.buf, n)
    self.bits = self.bits - n
    self.consumed_bits = self.consumed_bits + n
    return v
end

function BitReader:align_byte()
    local extra = self.consumed_bits % 8
    if extra ~= 0 then
        self:drop_bits(8 - extra)
    end
    self.pos = self.start + self.consumed_bits / 8
    self.buf = 0
    self.bits = 0
end

function BitReader:byte_pos()
    return self.start + self.consumed_bits / 8
end

function BitReader:skip_bytes(n)
    self.consumed_bits = self.consumed_bits + n * 8
    self.pos = self.start + self.consumed_bits / 8
    self.buf = 0
    self.bits = 0
end

function BitReader:compressed_bytes()
    return floor((self.consumed_bits + 7) / 8)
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
    local lookup_bits = min(max_bits, LOOKUP_BITS)
    local lookup = {}
    local lookup_len = {}
    local lookup_mask = lshift(1, lookup_bits) - 1
    for symbol = 0, #lengths - 1 do
        local len = lengths[symbol + 1]
        if len > 0 then
            local c = next_code[len]
            next_code[len] = c + 1
            local reversed = reverse_bits(c, len)
            maps[len] = maps[len] or {}
            maps[len][reversed] = symbol
            if len <= lookup_bits then
                local step = lshift(1, len)
                local limit = lshift(1, lookup_bits)
                for fill = reversed, limit - 1, step do
                    local idx = fill + 1
                    lookup[idx] = symbol
                    lookup_len[idx] = len
                end
            end
        end
    end
    return { maps = maps, max_bits = max_bits, lookup = lookup, lookup_len = lookup_len, lookup_bits = lookup_bits, lookup_mask = lookup_mask }
end

local function decode_symbol(br, huff)
    local lookup_bits = huff.lookup_bits
    if lookup_bits and lookup_bits > 0 then
        while br.bits < lookup_bits do
            br.buf = br.buf + lshift(byte(br.data, br.pos) or 0, br.bits)
            br.pos = br.pos + 1
            br.bits = br.bits + 8
        end
        local idx = band(br.buf, huff.lookup_mask) + 1
        local symbol = huff.lookup[idx]
        if symbol then
            local len = huff.lookup_len[idx]
            br.buf = rshift(br.buf, len)
            br.bits = br.bits - len
            br.consumed_bits = br.consumed_bits + len
            return symbol
        end
    end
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
    local out_len = #out
    local data = br.data
    local pos = br.pos
    local buf = br.buf
    local bits = br.bits
    local consumed_bits = br.consumed_bits
    local lit_lookup = litlen.lookup
    local lit_lookup_len = litlen.lookup_len
    local lit_lookup_bits = litlen.lookup_bits
    local lit_lookup_mask = litlen.lookup_mask
    local lit_maps = litlen.maps
    local lit_max_bits = litlen.max_bits
    local dist_lookup = dist.lookup
    local dist_lookup_len = dist.lookup_len
    local dist_lookup_bits = dist.lookup_bits
    local dist_lookup_mask = dist.lookup_mask
    local dist_maps = dist.maps
    local dist_max_bits = dist.max_bits
    while true do
        while bits < lit_lookup_bits do
            buf = buf + lshift(byte(data, pos) or 0, bits)
            pos = pos + 1
            bits = bits + 8
        end
        local idx = band(buf, lit_lookup_mask) + 1
        local sym = lit_lookup[idx]
        if sym then
            local len = lit_lookup_len[idx]
            buf = rshift(buf, len)
            bits = bits - len
            consumed_bits = consumed_bits + len
        else
            local code = 0
            for len = 1, lit_max_bits do
                if bits == 0 then
                    buf = byte(data, pos) or 0
                    pos = pos + 1
                    bits = 8
                end
                code = code + lshift(band(buf, 1), len - 1)
                buf = rshift(buf, 1)
                bits = bits - 1
                consumed_bits = consumed_bits + 1
                local m = lit_maps[len]
                sym = m and m[code]
                if sym then
                    break
                end
            end
            if not sym then
                error("invalid deflate huffman code")
            end
        end
        if sym < 256 then
            out_len = out_len + 1
            out[out_len] = byte_char[sym]
        elseif sym == 256 then
            br.pos = pos
            br.buf = buf
            br.bits = bits
            br.consumed_bits = consumed_bits
            return
        else
            local idx = sym - 256
            local extra = length_extra[idx]
            local len = length_base[idx]
            if extra ~= 0 then
                while bits < extra do
                    buf = buf + lshift(byte(data, pos) or 0, bits)
                    pos = pos + 1
                    bits = bits + 8
                end
                len = len + band(buf, bit_mask[extra])
                buf = rshift(buf, extra)
                bits = bits - extra
                consumed_bits = consumed_bits + extra
            end
            while bits < dist_lookup_bits do
                buf = buf + lshift(byte(data, pos) or 0, bits)
                pos = pos + 1
                bits = bits + 8
            end
            local didx = band(buf, dist_lookup_mask) + 1
            local dsym = dist_lookup[didx]
            if dsym then
                local dlen = dist_lookup_len[didx]
                buf = rshift(buf, dlen)
                bits = bits - dlen
                consumed_bits = consumed_bits + dlen
            else
                local code = 0
                for dlen = 1, dist_max_bits do
                    if bits == 0 then
                        buf = byte(data, pos) or 0
                        pos = pos + 1
                        bits = 8
                    end
                    code = code + lshift(band(buf, 1), dlen - 1)
                    buf = rshift(buf, 1)
                    bits = bits - 1
                    consumed_bits = consumed_bits + 1
                    local m = dist_maps[dlen]
                    dsym = m and m[code]
                    if dsym then
                        break
                    end
                end
                if not dsym then
                    error("invalid deflate huffman code")
                end
            end
            dsym = dsym + 1
            extra = dist_extra[dsym]
            local distance = dist_base[dsym]
            if extra ~= 0 then
                while bits < extra do
                    buf = buf + lshift(byte(data, pos) or 0, bits)
                    pos = pos + 1
                    bits = bits + 8
                end
                distance = distance + band(buf, bit_mask[extra])
                buf = rshift(buf, extra)
                bits = bits - extra
                consumed_bits = consumed_bits + extra
            end
            local start = out_len - distance + 1
            for i = 0, len - 1 do
                out_len = out_len + 1
                out[out_len] = out[start + i]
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
    local cmf = byte(data, pos) or 0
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
            local pos = br:byte_pos()
            local len = (byte(data, pos) or 0) + (byte(data, pos + 1) or 0) * 256
            out[#out + 1] = data:sub(pos + 4, pos + len + 3)
            br:skip_bytes(len + 4)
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
    return concat(out), 2 + br:compressed_bytes() + 4
end

return M
