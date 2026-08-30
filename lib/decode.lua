local Util = loadModule("lib.util", { immediate = true })
local Zlib = loadModule("lib.zlib", { immediate = true })
local Sha1 = loadModule("lib.sha1", { immediate = true })
local Progress = loadModule("lib.progress", { immediate = true })

local bit = Util.bit
local band, lshift, rshift = bit.band, bit.lshift, bit.rshift
local byte = string.byte
local concat = table.concat

local Decode = {}

local function object_oid(kind, content)
    return Sha1.object_hex(kind, content)
end

local type_names = {
    [1] = "commit",
    [2] = "tree",
    [3] = "blob",
    [4] = "tag",
}

local function read_be32(data, pos)
    return lshift(byte(data, pos) or 0, 24) + lshift(byte(data, pos + 1) or 0, 16) + lshift(byte(data, pos + 2) or 0, 8) + (byte(data, pos + 3) or 0)
end

local function read_varint(buf, p)
    local n, shift = 0, 0
    while true do
        local b = byte(buf, p) or 0
        p = p + 1
        n = n + lshift(band(b, 0x7f), shift)
        if band(b, 0x80) == 0 then
            return n, p
        end
        shift = shift + 7
    end
end

local function apply_delta(base, delta, progress)
    local _, p = read_varint(delta, 1)
    local target_size
    target_size, p = read_varint(delta, p)
    local out = {}
    local out_len = 0
    while p <= #delta do
        local cmd = byte(delta, p) or 0
        p = p + 1
        if band(cmd, 0x80) ~= 0 then
            local cp_off, cp_size = 0, 0
            if band(cmd, 0x01) ~= 0 then cp_off = cp_off + (byte(delta, p) or 0); p = p + 1 end
            if band(cmd, 0x02) ~= 0 then cp_off = cp_off + lshift(byte(delta, p) or 0, 8); p = p + 1 end
            if band(cmd, 0x04) ~= 0 then cp_off = cp_off + lshift(byte(delta, p) or 0, 16); p = p + 1 end
            if band(cmd, 0x08) ~= 0 then cp_off = cp_off + lshift(byte(delta, p) or 0, 24); p = p + 1 end
            if band(cmd, 0x10) ~= 0 then cp_size = cp_size + (byte(delta, p) or 0); p = p + 1 end
            if band(cmd, 0x20) ~= 0 then cp_size = cp_size + lshift(byte(delta, p) or 0, 8); p = p + 1 end
            if band(cmd, 0x40) ~= 0 then cp_size = cp_size + lshift(byte(delta, p) or 0, 16); p = p + 1 end
            if cp_size == 0 then cp_size = 0x10000 end
            local chunk = base:sub(cp_off + 1, cp_off + cp_size)
            if #chunk ~= cp_size then
                error("delta copy runs past the end of the base object")
            end
            out[#out + 1] = chunk
            out_len = out_len + #chunk
        elseif cmd ~= 0 then
            local chunk = delta:sub(p, p + cmd - 1)
            if #chunk ~= cmd then
                error("delta insert runs past the end of the delta")
            end
            out[#out + 1] = chunk
            out_len = out_len + #chunk
            p = p + cmd
        else
            error("invalid zero delta opcode")
        end
        Progress.maybe(progress or Decode)
    end
    if out_len ~= target_size then
        error("delta target size mismatch")
    end
    return concat(out)
end

function Decode.parse_pack(data, progress)
    if data:sub(1, 4) ~= "PACK" then
        error("upload-pack response did not contain a PACK")
    end
    local version = read_be32(data, 5)
    if version ~= 2 and version ~= 3 then
        error("unsupported pack version " .. tostring(version))
    end
    local count = read_be32(data, 9)
    local pos = 13
    local entries = {}
    local by_offset = {}
    local by_oid = {}
    local delta_total = 0
    local pack_bytes_read = 12

    for i = 1, count do
        local offset = pos
        local c = byte(data, pos) or 0
        pos = pos + 1
        local obj_type = band(rshift(c, 4), 7)
        local size = band(c, 15)
        local shift = 4
        while band(c, 0x80) ~= 0 do
            c = byte(data, pos) or 0
            pos = pos + 1
            size = size + lshift(band(c, 0x7f), shift)
            shift = shift + 7
        end

        local base_offset
        local base_oid
        if obj_type == 6 then
            delta_total = delta_total + 1
            local b = byte(data, pos) or 0
            pos = pos + 1
            base_offset = band(b, 0x7f)
            while band(b, 0x80) ~= 0 do
                b = byte(data, pos) or 0
                pos = pos + 1
                base_offset = lshift(base_offset + 1, 7) + band(b, 0x7f)
            end
            base_offset = offset - base_offset
        elseif obj_type == 7 then
            delta_total = delta_total + 1
            base_oid = Util.bin_to_hex(data:sub(pos, pos + 19))
            pos = pos + 20
        end

        local content, consumed = Zlib.inflate(data, pos)
        pos = pos + consumed
        pack_bytes_read = pos - 1
        local entry = {
            offset = offset,
            pack_type = obj_type,
            size = size,
            content = content,
            base_offset = base_offset,
            base_oid = base_oid,
        }
        entries[#entries + 1] = entry
        by_offset[offset] = entry
        if progress then
            progress:receiving(i, count, pack_bytes_read)
        end
        Progress.maybe(progress or Decode)
    end

    local resolved_deltas = 0
    local resolve

    local function find_by_oid(oid)
        local existing = by_oid[oid]
        if existing then
            return existing
        end
        for i = 1, #entries do
            local candidate = entries[i]
            if not candidate.resolving then
                local _, _, candidate_oid = resolve(candidate)
                if candidate_oid == oid then
                    return candidate
                end
            end
        end
    end

    resolve = function(entry)
        if entry.kind then
            return entry.kind, entry.content, entry.oid
        end
        entry.resolving = true
        if entry.pack_type >= 1 and entry.pack_type <= 4 then
            entry.kind = type_names[entry.pack_type]
        else
            local base = entry.base_offset and by_offset[entry.base_offset] or find_by_oid(entry.base_oid)
            if not base then
                error("thin pack references missing base")
            end
            local base_kind, base_content = resolve(base)
            entry.kind = base_kind
            entry.content = apply_delta(base_content, entry.content, progress, true)
            resolved_deltas = resolved_deltas + 1
            if progress then
                progress:resolving(resolved_deltas, delta_total)
            end
        end
        entry.oid = object_oid(entry.kind, entry.content)
        by_oid[entry.oid] = entry
        entry.resolving = nil
        return entry.kind, entry.content, entry.oid
    end

    for i = 1, #entries do
        resolve(entries[i])
        Progress.maybe(progress or Decode)
    end
    if progress and delta_total == 0 then
        progress:resolving(0, 0)
    end
    return entries
end

local function parse_pack_entries(data, progress)
    if data:sub(1, 4) ~= "PACK" then
        error("upload-pack response did not contain a PACK")
    end
    local version = read_be32(data, 5)
    if version ~= 2 and version ~= 3 then
        error("unsupported pack version " .. tostring(version))
    end
    local count = read_be32(data, 9)
    local pos = 13
    local entries = {}
    local by_offset = {}
    local delta_total = 0

    for i = 1, count do
        local offset = pos
        local c = byte(data, pos) or 0
        pos = pos + 1
        local obj_type = band(rshift(c, 4), 7)
        local size = band(c, 15)
        local shift = 4
        while band(c, 0x80) ~= 0 do
            c = byte(data, pos) or 0
            pos = pos + 1
            size = size + lshift(band(c, 0x7f), shift)
            shift = shift + 7
        end

        local base_offset
        local base_oid
        if obj_type == 6 then
            delta_total = delta_total + 1
            local b = byte(data, pos) or 0
            pos = pos + 1
            base_offset = band(b, 0x7f)
            while band(b, 0x80) ~= 0 do
                b = byte(data, pos) or 0
                pos = pos + 1
                base_offset = lshift(base_offset + 1, 7) + band(b, 0x7f)
            end
            base_offset = offset - base_offset
        elseif obj_type == 7 then
            delta_total = delta_total + 1
            base_oid = Util.bin_to_hex(data:sub(pos, pos + 19))
            pos = pos + 20
        end

        local compressed_pos = pos
        local raw_content, consumed = Zlib.inflate(data, pos)
        pos = pos + consumed
        local entry = {
            offset = offset,
            pack_type = obj_type,
            size = size,
            compressed_pos = compressed_pos,
            raw_content = raw_content,
            base_offset = base_offset,
            base_oid = base_oid,
        }
        entries[#entries + 1] = entry
        by_offset[offset] = entry
        if progress then
            progress:receiving(i, count, pos - 1)
        end
        Progress.maybe(progress or Decode)
    end

    return entries, by_offset, delta_total
end

local function resolve_pack_entries(data, entries, by_offset, delta_total, progress, opts)
    opts = opts or {}
    local by_oid = {}
    local resolved_deltas = 0
    local resolve

    local function inflate_entry(entry)
        return entry.content or entry.raw_content or Zlib.inflate(data, entry.compressed_pos)
    end

    local function find_by_oid(oid)
        local existing = by_oid[oid]
        if existing then
            return existing
        end
        for i = 1, #entries do
            local candidate = entries[i]
            if not candidate.resolving then
                local _, _, candidate_oid = resolve(candidate)
                if candidate_oid == oid then
                    return candidate
                end
            end
        end
    end

    resolve = function(entry)
        if entry.oid then
            if entry.content then
                return entry.kind, entry.content, entry.oid
            end
            if entry.resolved_content then
                return entry.kind, entry.resolved_content, entry.oid
            end
            local content = inflate_entry(entry)
            if entry.pack_type >= 1 and entry.pack_type <= 4 then
                return entry.kind, content, entry.oid
            end
            local base = entry.base_offset and by_offset[entry.base_offset] or find_by_oid(entry.base_oid)
            if not base then
                error("thin pack references missing base")
            end
            local base_kind, base_content = resolve(base)
            local resolved = apply_delta(base_content, content, progress, true)
            return base_kind, resolved, entry.oid
        end
        entry.resolving = true
        local content = inflate_entry(entry)
        if entry.pack_type >= 1 and entry.pack_type <= 4 then
            entry.kind = type_names[entry.pack_type]
        else
            local base = entry.base_offset and by_offset[entry.base_offset] or find_by_oid(entry.base_oid)
            if not base then
                error("thin pack references missing base")
            end
            local base_kind, base_content = resolve(base)
            entry.kind = base_kind
            content = apply_delta(base_content, content, progress)
            resolved_deltas = resolved_deltas + 1
            if progress then
                progress:resolving(resolved_deltas, delta_total)
            end
        end
        if entry.pack_type == 6 or entry.pack_type == 7 then
            entry.resolved_content = content
        end
        entry.oid = object_oid(entry.kind, content)
        if opts.keep_content then
            entry.content = content
        end
        entry.raw_content = nil
        by_oid[entry.oid] = entry
        entry.resolving = nil
        return entry.kind, content, entry.oid
    end

    for i = 1, #entries do
        resolve(entries[i])
        Progress.maybe(progress or Decode)
    end
    for i = 1, #entries do
        if not opts.keep_content then
            entries[i].content = nil
        end
        entries[i].resolved_content = nil
        entries[i].raw_content = nil
    end
    return by_oid
end

function Decode.index_pack(data, progress, opts)
    local entries, by_offset, delta_total = parse_pack_entries(data, progress)
    resolve_pack_entries(data, entries, by_offset, delta_total, progress, opts)
    return entries
end

function Decode.read_object(data, entries, oid, progress)
    local by_offset = {}
    local by_oid = {}
    for i = 1, #entries do
        local entry = entries[i]
        by_offset[entry.offset] = entry
        if entry.oid then
            by_oid[entry.oid] = entry
        end
    end
    local target = by_oid[oid]
    if not target then
        error("object not found in pack: " .. oid)
    end
    local resolve
    resolve = function(entry)
        local content = Zlib.inflate(data, entry.compressed_pos)
        if entry.pack_type >= 1 and entry.pack_type <= 4 then
            return type_names[entry.pack_type], content
        end
        local base = entry.base_offset and by_offset[entry.base_offset] or by_oid[entry.base_oid]
        if not base then
            error("thin pack references missing base")
        end
        local base_kind, base_content = resolve(base)
        return base_kind, apply_delta(base_content, content, progress)
    end
    return resolve(target)
end

local function parse_pack_entry_header(data, offset)
    local pos = offset
    local c = byte(data, pos) or 0
    pos = pos + 1
    local obj_type = band(rshift(c, 4), 7)
    local size = band(c, 15)
    local shift = 4
    while band(c, 0x80) ~= 0 do
        c = byte(data, pos) or 0
        pos = pos + 1
        size = size + lshift(band(c, 0x7f), shift)
        shift = shift + 7
    end

    local base_offset
    local base_oid
    if obj_type == 6 then
        local b = byte(data, pos) or 0
        pos = pos + 1
        base_offset = band(b, 0x7f)
        while band(b, 0x80) ~= 0 do
            b = byte(data, pos) or 0
            pos = pos + 1
            base_offset = lshift(base_offset + 1, 7) + band(b, 0x7f)
        end
        base_offset = offset - base_offset
    elseif obj_type == 7 then
        base_oid = Util.bin_to_hex(data:sub(pos, pos + 19))
        pos = pos + 20
    end

    return {
        offset = offset,
        pack_type = obj_type,
        size = size,
        compressed_pos = pos,
        base_offset = base_offset,
        base_oid = base_oid,
    }
end

function Decode.read_object_at(data, offset, oid, oid_to_offset, progress, verify)
    local cache = {}
    local resolve
    resolve = function(entry_offset)
        local entry = cache[entry_offset]
        if entry and entry.kind then
            return entry.kind, entry.content
        end
        entry = entry or parse_pack_entry_header(data, entry_offset)
        cache[entry_offset] = entry
        local content = Zlib.inflate(data, entry.compressed_pos)
        if entry.pack_type >= 1 and entry.pack_type <= 4 then
            entry.kind = type_names[entry.pack_type]
        else
            local base_offset = entry.base_offset or (oid_to_offset and oid_to_offset[entry.base_oid])
            if not base_offset then
                error("thin pack references missing base")
            end
            local base_kind, base_content = resolve(base_offset)
            entry.kind = base_kind
            content = apply_delta(base_content, content, progress)
        end
        entry.content = content
        return entry.kind, entry.content
    end

    local kind, content = resolve(offset)
    if verify and oid and object_oid(kind, content) ~= oid then
        error("packed object checksum mismatch " .. oid)
    end
    return kind, content
end

return Decode
