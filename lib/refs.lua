local FS = loadModule("lib.fs")
local Util = loadModule("lib.util")
local ConfigStore = loadModule("lib.config_store")

local Refs = {}

function Refs.read_packed(git_dir)
    local packed = {}
    local path = FS.path_join(git_dir, "packed-refs")
    if not FS.exists(path) then
        return packed
    end
    for _, line in ipairs(Util.split_lines(FS.read_file(path))) do
        if line ~= "" and not line:match("^#") and not line:match("^%^") then
            local oid, ref = line:match("^(%x+)%s+(.+)$")
            if oid and ref then
                packed[ref] = oid
            end
        end
    end
    return packed
end

function Refs.read(git_dir, ref)
    local path = FS.path_join(git_dir, ref)
    if FS.exists(path) then
        return Util.trim_newline(FS.read_file(path))
    end
    return Refs.read_packed(git_dir)[ref]
end

function Refs.head_ref(git_dir)
    local head = Util.trim_newline(FS.read_file(FS.path_join(git_dir, "HEAD")))
    return head:match("^ref: (.+)$")
end

function Refs.head_oid(git_dir)
    local ref = Refs.head_ref(git_dir)
    if ref then
        return Refs.read(git_dir, ref)
    end
    return Util.trim_newline(FS.read_file(FS.path_join(git_dir, "HEAD")))
end

function Refs.zero_oid()
    return string.rep("0", 40)
end

function Refs.reflog_ident(git_dir)
    local identity = ConfigStore.reflog_identity(git_dir)
    return identity.name .. " <" .. identity.email .. ">"
end

function Refs.append_reflog(git_dir, ref, old_oid, new_oid, message)
    if not ref or ref == "" then
        return
    end
    old_oid = old_oid or Refs.zero_oid()
    new_oid = new_oid or Refs.zero_oid()
    local line = old_oid .. " " .. new_oid .. " " .. Refs.reflog_ident(git_dir) .. " " .. tostring(Util.unix_time()) .. " +0000"
    if message and message ~= "" then
        line = line .. "\t" .. message
    end
    line = line .. "\n"
    local path = FS.path_join(git_dir, "logs", ref)
    local existing = FS.exists(path) and FS.read_file(path) or ""
    FS.write_file(path, existing .. line)
end

function Refs.write(git_dir, ref, oid, message)
    local old = Refs.read(git_dir, ref) or Refs.zero_oid()
    FS.write_file(FS.path_join(git_dir, ref), oid .. "\n")
    Refs.append_reflog(git_dir, ref, old, oid, message)
end

function Refs.update_head(git_dir, oid, message)
    local ref = Refs.head_ref(git_dir)
    if ref then
        local old = Refs.read(git_dir, ref) or Refs.zero_oid()
        Refs.write(git_dir, ref, oid, message or "update by ccgit")
        Refs.append_reflog(git_dir, "HEAD", old, oid, message or "update by ccgit")
    else
        local old = Util.trim_newline(FS.read_file(FS.path_join(git_dir, "HEAD")))
        FS.write_file(FS.path_join(git_dir, "HEAD"), oid .. "\n")
        Refs.append_reflog(git_dir, "HEAD", old, oid, message or "update by ccgit")
    end
end

function Refs.current_branch(git_dir)
    local ref = Refs.head_ref(git_dir)
    return ref and ref:match("^refs/heads/(.+)$")
end

function Refs.collect(git_dir)
    local refs = {}
    local seen = {}
    local function walk(prefix)
        local dir = FS.path_join(git_dir, prefix)
        if not FS.exists(dir) then
            return
        end
        for _, name in ipairs(FS.list(dir)) do
            local rel = prefix .. "/" .. name
            local full = FS.path_join(git_dir, rel)
            if FS.isDir(full) then
                walk(rel)
            else
                refs[#refs + 1] = {
                    name = rel,
                    oid = Util.trim_newline(FS.read_file(full)),
                }
                seen[rel] = true
            end
        end
    end
    walk("refs")
    for ref, oid in pairs(Refs.read_packed(git_dir)) do
        if not seen[ref] then
            refs[#refs + 1] = { name = ref, oid = oid }
        end
    end
    table.sort(refs, function(a, b) return a.name < b.name end)
    return refs
end

return Refs
