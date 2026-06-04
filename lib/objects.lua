local FS = loadModule("lib.fs")
local Util = loadModule("lib.util")
local Sha1 = loadModule("lib.sha1")
local Zlib = loadModule("lib.zlib")
local Decode = loadModule("lib.decode")
local Progress = loadModule("lib.progress")
local ConfigStore = loadModule("lib.config_store")
local Refs = loadModule("lib.refs")

local Objects = {}
local pack_cache = {}

function Objects.repo_git_dir(repo)
    return FS.path_join(repo, ".git")
end

function Objects.object_oid(kind, content)
    return Sha1.hex(kind .. " " .. tostring(#content) .. "\0" .. content)
end

function Objects.loose_path(git_dir, oid)
    return FS.path_join(git_dir, "objects", oid:sub(1, 2), oid:sub(3))
end

function Objects.has_loose(git_dir, oid)
    return FS.exists(Objects.loose_path(git_dir, oid))
end

function Objects.write_loose_known(git_dir, oid, kind, content)
    local file = Objects.loose_path(git_dir, oid)
    if not FS.exists(file) then
        FS.write_file(file, Zlib.store(kind .. " " .. tostring(#content) .. "\0" .. content))
    end
    return oid
end

function Objects.write_loose(git_dir, kind, content)
    return Objects.write_loose_known(git_dir, Objects.object_oid(kind, content), kind, content)
end

function Objects.read_loose(git_dir, oid)
    local file = Objects.loose_path(git_dir, oid)
    if FS.exists(file) then
        local inflated = Zlib.inflate(FS.read_file(file))
        local nul = inflated:find("\0", 1, true)
        local header = inflated:sub(1, nul - 1)
        local kind = header:match("^(%S+) ")
        return kind, inflated:sub(nul + 1)
    end
    local kind, content = Objects.read_packed(git_dir, oid)
    if kind then
        return kind, content
    end
    error("missing object " .. oid)
end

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
            local raw_offset = read_u32_be(data, offsets_pos + (n - 1) * 4)
            local offset = raw_offset
            if raw_offset >= 2147483648 then
                offset = read_u64_be(data, large_pos + (raw_offset - 2147483648) * 8)
            end
            rows[#rows + 1] = {
                oid = Util.bin_to_hex(data:sub(names_pos + (n - 1) * 20, names_pos + n * 20 - 1)),
                offset = offset,
            }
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

local function repo_pack_cache(git_dir)
    local cached = pack_cache[git_dir]
    if cached then
        return cached
    end
    cached = { oid_to_pack = {}, packs = {} }
    pack_cache[git_dir] = cached
    local pack_dir = FS.path_join(git_dir, "objects", "pack")
    if not FS.exists(pack_dir) then
        return cached
    end
    for _, name in ipairs(FS.list(pack_dir)) do
        if name:match("%.idx$") then
            local idx_path = FS.path_join(pack_dir, name)
            local pack_path = idx_path:gsub("%.idx$", ".pack")
            if FS.exists(pack_path) then
                local pack_info = { idx_path = idx_path, pack_path = pack_path }
                pack_info.oid_to_offset = {}
                cached.packs[#cached.packs + 1] = pack_info
                for _, row in ipairs(parse_pack_index(FS.read_file(idx_path))) do
                    pack_info.oid_to_offset[row.oid] = row.offset + 1
                    cached.oid_to_pack[row.oid] = pack_info
                end
            end
        end
    end
    return cached
end

function Objects.read_packed(git_dir, oid)
    local cache = repo_pack_cache(git_dir)
    local pack_info = cache.oid_to_pack[oid]
    if not pack_info then
        return nil
    end
    if not pack_info.data then
        pack_info.data = FS.read_file(pack_info.pack_path)
    end
    return Decode.read_object_at(pack_info.data, pack_info.oid_to_offset[oid], oid, pack_info.oid_to_offset)
end

function Objects.write_pack_entries_loose(git_dir, pack, entries, progress)
    for _, entry in ipairs(entries) do
        local kind, content = Decode.read_object(pack, entries, entry.oid, progress)
        Objects.write_loose_known(git_dir, entry.oid, kind, content)
        Progress.maybe(progress or Objects)
    end
end

function Objects.parse_commit(content)
    local meta, message = content:match("^(.-)\n\n(.*)$")
    meta = meta or content
    local commit = { parents = {}, message = message or "" }
    for _, line in ipairs(Util.split_lines(meta)) do
        local k, v = line:match("^(%S+) (.*)$")
        if k == "tree" then
            commit.tree = v
        elseif k == "parent" then
            commit.parents[#commit.parents + 1] = v
        end
    end
    return commit
end

function Objects.write_commit(git_dir, tree, parents, message, opts)
    local now = Util.unix_time(opts.time)
    local identity = opts.name and opts.email and { name = opts.name, email = opts.email } or ConfigStore.require_identity(git_dir)
    local name = identity.name
    local email = identity.email
    local ident = name .. " <" .. email .. "> " .. tostring(now) .. " +0000"
    local parts = { "tree " .. tree .. "\n" }
    for _, parent in ipairs(parents) do
        if parent and parent ~= "" then
            parts[#parts + 1] = "parent " .. parent .. "\n"
        end
    end
    parts[#parts + 1] = "author " .. ident .. "\n"
    parts[#parts + 1] = "committer " .. ident .. "\n\n"
    parts[#parts + 1] = message:gsub("\n*$", "") .. "\n"
    return Objects.write_loose(git_dir, "commit", table.concat(parts))
end

function Objects.parse_tree(content)
    local entries = {}
    local pos = 1
    while pos <= #content do
        local sp = content:find(" ", pos, true)
        local nul = content:find("\0", sp + 1, true)
        entries[#entries + 1] = {
            mode = content:sub(pos, sp - 1),
            name = content:sub(sp + 1, nul - 1),
            oid = Util.bin_to_hex(content:sub(nul + 1, nul + 20)),
        }
        pos = nul + 21
        Progress.maybe(Objects)
    end
    return entries
end

local function be32(data, pos)
    return Util.byte(data, pos) * 16777216
        + Util.byte(data, pos + 1) * 65536
        + Util.byte(data, pos + 2) * 256
        + Util.byte(data, pos + 3)
end

local function be16(data, pos)
    return Util.byte(data, pos) * 256 + Util.byte(data, pos + 1)
end

local function pack32(n)
    n = n or 0
    return string.char(
        math.floor(n / 16777216) % 256,
        math.floor(n / 65536) % 256,
        math.floor(n / 256) % 256,
        n % 256
    )
end

local function pack16(n)
    n = n or 0
    return string.char(math.floor(n / 256) % 256, n % 256)
end

local function parse_octal(text)
    local n = 0
    for i = 1, #text do
        n = n * 8 + tonumber(text:sub(i, i))
    end
    return n
end

local function format_mode(mode)
    return string.format("%o", mode)
end

function Objects.read_index(git_dir)
    local path = FS.path_join(git_dir, "index")
    local index = {}
    if not FS.exists(path) then
        return index
    end
    local data = FS.read_file(path)
    if data:sub(1, 4) ~= "DIRC" then
        error("invalid git index")
    end
    local version = be32(data, 5)
    if version ~= 2 and version ~= 3 then
        error("unsupported git index version " .. tostring(version))
    end
    local count = be32(data, 9)
    local pos = 13
    for _ = 1, count do
        local entry_start = pos
        local ctime = be32(data, pos)
        local ctime_nsec = be32(data, pos + 4)
        local mtime = be32(data, pos + 8)
        local mtime_nsec = be32(data, pos + 12)
        local dev = be32(data, pos + 16)
        local ino = be32(data, pos + 20)
        local mode = be32(data, pos + 24)
        local uid = be32(data, pos + 28)
        local gid = be32(data, pos + 32)
        local size = be32(data, pos + 36)
        local oid = Util.bin_to_hex(data:sub(pos + 40, pos + 59))
        local flags = be16(data, pos + 60)
        local extended
        pos = pos + 62
        if (flags % 32768) >= 16384 and version >= 3 then
            extended = be16(data, pos)
            pos = pos + 2
        end
        local name_end = data:find("\0", pos, true)
        local name = data:sub(pos, name_end - 1)
        pos = name_end + 1
        local entry_len = pos - entry_start
        local pad = (8 - (entry_len % 8)) % 8
        pos = pos + pad
        index[name] = {
            mode = format_mode(mode),
            oid = oid,
            ctime = ctime,
            ctime_nsec = ctime_nsec,
            mtime = mtime,
            mtime_nsec = mtime_nsec,
            dev = dev,
            ino = ino,
            uid = uid,
            gid = gid,
            size = size,
            assume_unchanged = flags >= 32768,
            skip_worktree = extended and (extended % 32768) >= 16384 or false,
            fsmonitor_valid = extended and (extended % 16384) >= 8192 or false,
        }
        Progress.maybe(Objects)
    end
    return index
end

function Objects.read_index_version(git_dir)
    local path = FS.path_join(git_dir, "index")
    if not FS.exists(path) then
        return 2
    end
    local data = FS.read_file(path)
    if data:sub(1, 4) ~= "DIRC" then
        error("invalid git index")
    end
    return be32(data, 5)
end

local function stored_index_stat(entry)
    return {
        ctime = entry.ctime or 0,
        ctime_nsec = entry.ctime_nsec or 0,
        mtime = entry.mtime or 0,
        mtime_nsec = entry.mtime_nsec or 0,
        dev = entry.dev or 0,
        ino = entry.ino or 0,
        uid = entry.uid or 0,
        gid = entry.gid or 0,
        size = entry.size or 0,
    }
end

local function read_index_stat(repo, path, entry)
    if not entry._refresh_stat then
        return stored_index_stat(entry)
    end
    local full = repo and FS.path_join(repo, path)
    if full and FS.exists(full) and not FS.isDir(full) then
        local attrs = FS.attributes(full)
        local created = attrs.created or attrs.modified or 0
        local modified = attrs.modified or 0
        return {
            ctime = math.floor(created / 1000),
            ctime_nsec = (created % 1000) * 1000000,
            mtime = math.floor(modified / 1000),
            mtime_nsec = (modified % 1000) * 1000000,
            dev = attrs.dev or 0,
            ino = attrs.ino or 0,
            uid = attrs.uid or 0,
            gid = attrs.gid or 0,
            size = attrs.size or entry.size or 0,
        }
    end
    return stored_index_stat(entry)
end

function Objects.write_index(git_dir, index, repo, requested_version)
    local rows = {}
    for p, e in pairs(index) do
        rows[#rows + 1] = { path = p, entry = e }
    end
    table.sort(rows, function(a, b) return a.path < b.path end)
    local version = requested_version or 2
    if version ~= 2 and version ~= 3 then
        error("unsupported git index version " .. tostring(version))
    end
    for _, row in ipairs(rows) do
        if row.entry.skip_worktree or row.entry.fsmonitor_valid then
            version = 3
            break
        end
    end
    local parts = { "DIRC", pack32(version), pack32(#rows) }
    for _, row in ipairs(rows) do
        local path = row.path
        local entry = row.entry
        local mode = parse_octal(entry.mode or "100644")
        local stat = read_index_stat(repo, path, entry)
        local size = entry.size or stat.size or 0
        local flags = math.min(#path, 4095)
        if entry.assume_unchanged then
            flags = flags + 32768
        end
        local extended = 0
        if entry.skip_worktree then
            extended = extended + 16384
        end
        if entry.fsmonitor_valid then
            extended = extended + 8192
        end
        if extended ~= 0 then
            flags = flags + 16384
        end
        local entry_parts = {
            pack32(stat.ctime), pack32(stat.ctime_nsec),
            pack32(stat.mtime), pack32(stat.mtime_nsec),
            pack32(stat.dev), pack32(stat.ino),
            pack32(mode),
            pack32(stat.uid), pack32(stat.gid),
            pack32(size),
            Util.hex_to_bin(entry.oid),
            pack16(flags),
        }
        if extended ~= 0 then
            entry_parts[#entry_parts + 1] = pack16(extended)
        end
        entry_parts[#entry_parts + 1] = path
        entry_parts[#entry_parts + 1] = "\0"
        local entry_data = table.concat(entry_parts)
        local pad = (8 - (#entry_data % 8)) % 8
        parts[#parts + 1] = entry_data .. string.rep("\0", pad)
    end
    local body = table.concat(parts)
    FS.write_file(FS.path_join(git_dir, "index"), body .. Sha1.binary(body))
end

function Objects.materialize_tree(git_dir, root, tree_oid, prefix, index, progress)
    local kind, content = Objects.read_loose(git_dir, tree_oid)
    if kind ~= "tree" then
        error(tree_oid .. " is not a tree")
    end
    for _, entry in ipairs(Objects.parse_tree(content)) do
        local rel = prefix == "" and entry.name or (prefix .. "/" .. entry.name)
        local dest = FS.path_join(root, rel)
        if entry.mode == "40000" then
            FS.ensure_dir(dest)
            Objects.materialize_tree(git_dir, root, entry.oid, rel, index, progress)
        else
            local obj_kind, obj_content = Objects.read_loose(git_dir, entry.oid)
            if obj_kind ~= "blob" then
                error(entry.oid .. " is not a blob")
            end
            FS.write_file(dest, obj_content)
            index[rel] = { mode = entry.mode, oid = entry.oid, size = #obj_content, _refresh_stat = true }
        end
        Progress.maybe(progress or Objects)
    end
end

local function tree_to_index(git_dir, tree_oid, prefix, out, progress)
    out = out or {}
    local kind, content = Objects.read_loose(git_dir, tree_oid)
    if kind ~= "tree" then
        error(tree_oid .. " is not a tree")
    end
    for _, entry in ipairs(Objects.parse_tree(content)) do
        local path = prefix == "" and entry.name or (prefix .. "/" .. entry.name)
        if entry.mode == "40000" then
            tree_to_index(git_dir, entry.oid, path, out, progress)
        else
            out[path] = { mode = entry.mode, oid = entry.oid }
        end
        Progress.maybe(progress or Objects)
    end
    return out
end

function Objects.commit_index(git_dir, oid, progress)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        error(oid .. " is not a commit")
    end
    return tree_to_index(git_dir, Objects.parse_commit(content).tree, "", {}, progress)
end

local function same_index_entry(a, b)
    if not a and not b then
        return true
    end
    if not a or not b then
        return false
    end
    return a.oid == b.oid and a.mode == b.mode
end

local function sorted_unique(paths)
    local out = {}
    local seen = {}
    for _, path in ipairs(paths) do
        if not seen[path] then
            out[#out + 1] = path
            seen[path] = true
        end
    end
    table.sort(out)
    return out
end

local function checkout_abort_message(local_changes, untracked)
    local parts = {}
    if #local_changes > 0 then
        parts[#parts + 1] = "error: Your local changes to the following files would be overwritten by checkout:"
        parts[#parts + 1] = "\t" .. table.concat(sorted_unique(local_changes), "\n\t")
        parts[#parts + 1] = "Please commit your changes or stash them before you switch branches."
    end
    if #untracked > 0 then
        parts[#parts + 1] = "error: The following untracked working tree files would be overwritten by checkout:"
        parts[#parts + 1] = "\t" .. table.concat(sorted_unique(untracked), "\n\t")
        parts[#parts + 1] = "Please move or remove them before you switch branches."
    end
    parts[#parts + 1] = "Aborting"
    return table.concat(parts, "\n")
end

function Objects.checkout_conflicts(repo, oid)
    local git_dir = Objects.repo_git_dir(repo)
    local WorktreeState = loadModule("lib.worktree_state")
    local current_index = Objects.read_index(git_dir)
    local current_oid = Refs.head_oid(git_dir)
    local head_index = current_oid and current_oid ~= "" and Objects.commit_index(git_dir, current_oid) or {}
    local target_index = Objects.commit_index(git_dir, oid)
    local local_changes = {}
    local untracked = {}
    local index_modified = WorktreeState.index_modified(git_dir)

    local function changed_from_index(path, entry)
        local state = WorktreeState.state(repo, path, entry, index_modified)
        if state == "deleted" or state == "modified" then
            return true
        end
        if state == "check" then
            return WorktreeState.oid(repo, path) ~= entry.oid
        end
        return false
    end

    local staged_paths = {}
    for path in pairs(current_index) do
        staged_paths[path] = true
    end
    for path in pairs(head_index) do
        staged_paths[path] = true
    end
    for path in pairs(staged_paths) do
        if not same_index_entry(current_index[path], head_index[path]) then
            local_changes[#local_changes + 1] = path
        end
    end

    for path, entry in pairs(current_index) do
        if changed_from_index(path, entry) then
            local_changes[#local_changes + 1] = path
        end
    end

    for path in pairs(target_index) do
        if not current_index[path] and FS.exists(FS.path_join(repo, path)) then
            untracked[#untracked + 1] = path
        end
    end

    return sorted_unique(local_changes), sorted_unique(untracked)
end

function Objects.assert_checkout_safe(repo, oid)
    local local_changes, untracked = Objects.checkout_conflicts(repo, oid)
    if #local_changes > 0 or #untracked > 0 then
        error(checkout_abort_message(local_changes, untracked), 0)
    end
end

function Objects.checkout_commit(repo, oid, progress, opts)
    opts = opts or {}
    local git_dir = Objects.repo_git_dir(repo)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        error(oid .. " is not a commit")
    end
    if not opts.force and not opts.prechecked then
        Objects.assert_checkout_safe(repo, oid)
    end
    local old = Objects.read_index(git_dir)
    for p in pairs(old) do
        local full = FS.path_join(repo, p)
        if FS.exists(full) and not FS.isDir(full) then
            FS.delete(full)
        end
        Progress.maybe(progress or Objects)
    end
    local index = {}
    Objects.materialize_tree(git_dir, repo, Objects.parse_commit(content).tree, "", index, progress)
    Objects.write_index(git_dir, index, repo)
end

return Objects
