local Scope = loadModule("lib.scope")

local Repo = Scope.Repo
local FS = Scope.FS
local Util = Scope.Util
local Objects = Scope.Objects
local Decode = Scope.Decode
local Progress = Scope.Progress
local find_repo = Scope.find_repo
local resolve_from = Scope.resolve_from

    local function read_u32_be(data, pos)
        local a, b, c, d = string.byte(data, pos, pos + 3)
        return ((a or 0) * 16777216) + ((b or 0) * 65536) + ((c or 0) * 256) + (d or 0)
    end

    local function read_u64_be(data, pos)
        return read_u32_be(data, pos) * 4294967296 + read_u32_be(data, pos + 4)
    end

    local function parse_pack_index(data)
        local rows = {}
        if data:sub(1, 4) == "\255tOc" then
            local version = read_u32_be(data, 5)
            if version ~= 2 then
                error("unsupported pack index version " .. tostring(version))
            end
            local fanout_pos = 9
            local count = read_u32_be(data, fanout_pos + 255 * 4)
            local names_pos = fanout_pos + 256 * 4
            local crcs_pos = names_pos + count * 20
            local offsets_pos = crcs_pos + count * 4
            local large_pos = offsets_pos + count * 4
            for n = 1, count do
                local oid = Util.bin_to_hex(data:sub(names_pos + (n - 1) * 20, names_pos + n * 20 - 1))
                local crc = read_u32_be(data, crcs_pos + (n - 1) * 4)
                local raw_offset = read_u32_be(data, offsets_pos + (n - 1) * 4)
                local offset
                if raw_offset >= 2147483648 then
                    local large_index = raw_offset - 2147483648
                    offset = read_u64_be(data, large_pos + large_index * 8)
                else
                    offset = raw_offset
                end
                rows[#rows + 1] = { offset = offset, oid = oid, crc = crc }
            end
            return rows
        end
        local fanout_pos = 1
        local count = read_u32_be(data, fanout_pos + 255 * 4)
        local entries_pos = fanout_pos + 256 * 4
        for n = 1, count do
            local pos = entries_pos + (n - 1) * 24
            rows[#rows + 1] = {
                offset = read_u32_be(data, pos),
                oid = Util.bin_to_hex(data:sub(pos + 4, pos + 23)),
            }
        end
        return rows
    end

    function Repo.show_index(args)
        local i = 1
        while i <= #(args or {}) do
            local arg = args[i]
            if arg:match("^%-%-object%-format=") then
                local fmt = arg:match("=(.+)$")
                if fmt ~= "sha1" then
                    error("unsupported object format: " .. tostring(fmt))
                end
            elseif arg == "--object-format" then
                local fmt = args[i + 1]
                if fmt ~= "sha1" then
                    error("unsupported object format: " .. tostring(fmt))
                end
                i = i + 1
            elseif arg:sub(1, 1) == "-" then
                error("unsupported show-index option: " .. arg)
            end
            i = i + 1
        end
        local data = io.read("*a") or ""
        for _, row in ipairs(parse_pack_index(data)) do
            if row.crc then
                print(tostring(row.offset) .. " " .. row.oid .. " (" .. string.format("%08x", row.crc) .. ")")
            else
                print(tostring(row.offset) .. " " .. row.oid)
            end
        end
    end

    function Repo.verify_pack(args, cwd)
        local verbose = false
        local stat_only = false
        local paths = {}
        local i = 1
        while i <= #(args or {}) do
            local arg = args[i]
            if arg == "-v" or arg == "--verbose" then
                verbose = true
            elseif arg == "--no-verbose" then
                verbose = false
            elseif arg == "-s" or arg == "--stat-only" then
                stat_only = true
            elseif arg == "--no-stat-only" then
                stat_only = false
            elseif arg:match("^%-%-object%-format=") then
                local fmt = arg:match("=(.+)$")
                if fmt ~= "sha1" then
                    error("unsupported object format: " .. tostring(fmt))
                end
            elseif arg == "--object-format" then
                local fmt = args[i + 1]
                if fmt ~= "sha1" then
                    error("unsupported object format: " .. tostring(fmt))
                end
                i = i + 1
            elseif arg == "--" then
                for j = i + 1, #args do
                    paths[#paths + 1] = args[j]
                end
                break
            elseif arg:sub(1, 1) == "-" then
                error("unsupported verify-pack option: " .. arg)
            else
                paths[#paths + 1] = arg
            end
            i = i + 1
        end
        if #paths == 0 then
            error("usage: git verify-pack [-v|-s] <pack>.idx...")
        end
        for _, path_arg in ipairs(paths) do
            local idx_path = resolve_from(cwd or ".", path_arg)
            local pack_path = idx_path:gsub("%.idx$", ".pack")
            if pack_path == idx_path then
                pack_path = idx_path .. ".pack"
            end
            local idx_rows = parse_pack_index(FS.read_file(idx_path))
            local pack_data = FS.read_file(pack_path)
            local entries = Decode.parse_pack(pack_data)
            local by_oid = {}
            local offset_to_oid = {}
            local entry_by_offset = {}
            for _, entry in ipairs(entries) do
                by_oid[entry.oid] = entry
                offset_to_oid[entry.offset - 1] = entry.oid
                entry_by_offset[entry.offset - 1] = entry
            end
            for _, row in ipairs(idx_rows) do
                if not by_oid[row.oid] then
                    error(path_arg .. ": bad pack index; missing object " .. row.oid)
                end
            end
            local sorted_offsets = {}
            for _, row in ipairs(idx_rows) do
                sorted_offsets[#sorted_offsets + 1] = row.offset
            end
            table.sort(sorted_offsets)
            local compressed = {}
            for n, offset in ipairs(sorted_offsets) do
                local next_offset = sorted_offsets[n + 1] or (#pack_data - 20)
                compressed[offset] = next_offset - offset
            end
            local delta_count = 0
            local depth_cache = {}
            local function delta_base_oid(entry)
                if entry.base_oid then
                    return entry.base_oid
                end
                if entry.base_offset then
                    return offset_to_oid[entry.base_offset - 1]
                end
            end
            local function delta_depth(entry)
                if not entry or (entry.pack_type ~= 6 and entry.pack_type ~= 7) then
                    return 0
                end
                if depth_cache[entry.oid] then
                    return depth_cache[entry.oid]
                end
                local base_entry = entry.base_oid and by_oid[entry.base_oid] or entry_by_offset[(entry.base_offset or 1) - 1]
                local depth = 1 + delta_depth(base_entry)
                depth_cache[entry.oid] = depth
                return depth
            end
            if verbose then
                for _, offset in ipairs(sorted_offsets) do
                    local oid = offset_to_oid[offset]
                    local entry = by_oid[oid]
                    if entry.pack_type == 6 or entry.pack_type == 7 then
                        delta_count = delta_count + 1
                    end
                    local line = string.format("%s %-6s %d %d %d", oid, entry.kind, entry.size or #entry.content, compressed[offset] or 0, offset)
                    if entry.pack_type == 6 or entry.pack_type == 7 then
                        line = line .. " " .. tostring(delta_depth(entry)) .. " " .. tostring(delta_base_oid(entry))
                    end
                    print(line)
                end
            else
                for _, entry in ipairs(entries) do
                    if entry.pack_type == 6 or entry.pack_type == 7 then
                        delta_count = delta_count + 1
                    end
                end
            end
            if verbose or stat_only then
                print("non delta: " .. tostring(#entries - delta_count) .. " objects")
                if delta_count > 0 then
                    print("chain length = 1: " .. tostring(delta_count) .. " " .. (delta_count == 1 and "object" or "objects"))
                end
            end
            if verbose and not stat_only then
                print(pack_path .. ": ok")
            end
        end
    end

    function Repo.prune_packed(args, cwd)
        local _, git_dir = find_repo(cwd or ".")
        local dry_run = false
        local quiet = false
        for _, arg in ipairs(args or {}) do
            if arg == "-n" or arg == "--dry-run" then
                dry_run = true
            elseif arg == "--no-dry-run" then
                dry_run = false
            elseif arg == "-q" or arg == "--quiet" then
                quiet = true
            elseif arg == "--no-quiet" then
                quiet = false
            elseif arg:sub(1, 1) == "-" then
                error("unsupported prune-packed option: " .. arg)
            end
        end
        local packed = {}
        local pack_dir = FS.path_join(git_dir, "objects", "pack")
        if FS.exists(pack_dir) then
            for _, name in ipairs(FS.list(pack_dir)) do
                if name:match("%.idx$") then
                    for _, row in ipairs(parse_pack_index(FS.read_file(FS.path_join(pack_dir, name)))) do
                        packed[row.oid] = true
                    end
                end
            end
        end
        local oids = {}
        for oid in pairs(packed) do
            oids[#oids + 1] = oid
        end
        table.sort(oids)
        for _, oid in ipairs(oids) do
            local path = FS.path_join(git_dir, "objects", oid:sub(1, 2), oid:sub(3))
            if FS.exists(path) then
                if not quiet then
                    print("rm -f .git/objects/" .. oid:sub(1, 2) .. "/" .. oid:sub(3))
                end
                if not dry_run then
                    FS.delete(path)
                end
            end
        end
    end

    function Repo.unpack_objects(args, cwd)
        local _, git_dir = find_repo(cwd or ".")
        local dry_run = false
        for _, arg in ipairs(args or {}) do
            if arg == "-n" then
                dry_run = true
            elseif arg == "-q" or arg == "-r" or arg == "--strict" or arg:match("^%-%-strict=") then
            elseif arg:sub(1, 1) == "-" then
                error("unsupported unpack-objects option: " .. arg)
            end
        end
        local pack_data = io.read("*a") or ""
        local entries = Decode.parse_pack(pack_data)
        if dry_run then
            return
        end
        for _, entry in ipairs(entries) do
            Objects.write_loose(git_dir, entry.kind, entry.content)
            Progress.maybe(Repo)
        end
    end

return true
