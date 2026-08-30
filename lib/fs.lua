local Util = loadModule("lib.util")

local NativeFS = {}

local function native_parent(path)
    return (path:gsub("/+$", ""):match("^(.*)/[^/]+$")) or "."
end

function NativeFS.combine(a, b)
    if a == "" or a == "." then
        return b
    end
    if b == "" then
        return a
    end
    if b:sub(1, 1) == "/" then
        return b
    end
    return a:gsub("/+$", "") .. "/" .. b
end

function NativeFS.exists(path)
    local f = io.open(path, "rb")
    if f then
        f:close()
        return true
    end
    local ok = os.execute("[ -e " .. Util.shell_quote(path) .. " ] >/dev/null 2>&1")
    return ok == true or ok == 0
end

function NativeFS.isDir(path)
    local ok = os.execute("[ -d " .. Util.shell_quote(path) .. " ] >/dev/null 2>&1")
    return ok == true or ok == 0
end

function NativeFS.makeDir(path)
    os.execute("mkdir -p " .. Util.shell_quote(path))
end

function NativeFS.list(path)
    local h = io.popen("find " .. Util.shell_quote(path) .. " -mindepth 1 -maxdepth 1 -print 2>/dev/null | sort")
    local out = {}
    if h then
        for line in h:lines() do
            out[#out + 1] = line:match("([^/]+)$") or line
        end
        h:close()
    end
    return out
end

function NativeFS.delete(path)
    if NativeFS.exists(path) then
        os.remove(path)
    end
end

function NativeFS.getDir(path)
    return native_parent(path)
end

function NativeFS.getName(path)
    return path:match("([^/]+)$") or path
end

function NativeFS.open(path, mode)
    local handle = assert(io.open(path, mode))
    return {
        readAll = function()
            return handle:read("*a")
        end,
        write = function(_, data)
            return handle:write(data)
        end,
        close = function()
            return handle:close()
        end,
    }
end

function NativeFS.attributes(path)
    local h = io.popen("stat -f '%Fc %Fm %d %i %u %g %z' " .. Util.shell_quote(path) .. " 2>/dev/null")
    if h then
        local line = h:read("*l")
        h:close()
        if line then
            local ctime, mtime, dev, ino, uid, gid, size = line:match("^([%d%.]+) ([%d%.]+) (%d+) (%d+) (%d+) (%d+) (%d+)$")
            if ctime then
                return {
                    created = tonumber(ctime) * 1000,
                    modified = tonumber(mtime) * 1000,
                    dev = tonumber(dev),
                    ino = tonumber(ino),
                    uid = tonumber(uid),
                    gid = tonumber(gid),
                    size = tonumber(size),
                    isDir = NativeFS.isDir(path),
                    isReadOnly = false,
                }
            end
        end
    end
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a") or ""
    f:close()
    return { size = #data, isDir = false, isReadOnly = false, created = 0, modified = 0 }
end

local function wrap_cc_file(handle)
    return {
        readAll = function()
            return handle.readAll()
        end,
        write = function(_, data)
            return handle.write(data)
        end,
        close = function()
            return handle.close()
        end,
    }
end

local FS

if fs then
    FS = {
        combine = fs.combine,
        exists = fs.exists,
        isDir = fs.isDir,
        makeDir = fs.makeDir,
        list = fs.list,
        delete = fs.delete,
        getDir = fs.getDir,
        getName = fs.getName,
        attributes = fs.attributes,
        open = function(path, mode)
            return wrap_cc_file(assert(fs.open(path, mode)))
        end,
    }
else
    FS = NativeFS
end

function FS.path_join(...)
    local n = select("#", ...)
    local out = select(1, ...)
    for i = 2, n do
        local segment = select(i, ...)
        out = FS.combine(out, segment)
    end
    return out
end

function FS.ensure_dir(path)
    if path ~= "" and not FS.exists(path) then
        FS.makeDir(path)
    end
end

function FS.read_file(path)
    local f = FS.open(path, "rb")
    local data = f:readAll()
    f:close()
    return data or ""
end

function FS.write_file(path, data)
    FS.ensure_dir(FS.getDir(path))
    local f = FS.open(path, "wb")
    f:write(data)
    f:close()
end

function FS.delete_recursive(path)
    if FS.isDir(path) then
        for _, name in ipairs(FS.list(path)) do
            FS.delete_recursive(FS.path_join(path, name))
        end
    end
    FS.delete(path)
end

function FS.prune_empty_dirs(root, rel)
    local parts = {}
    for part in tostring(rel or ""):gmatch("[^/]+") do
        parts[#parts + 1] = part
    end
    for i = #parts - 1, 1, -1 do
        local dir = root
        for j = 1, i do
            dir = FS.path_join(dir, parts[j])
        end
        if not FS.isDir(dir) or #FS.list(dir) > 0 then
            return
        end
        FS.delete(dir)
    end
end

function FS.clear_obstruction(root, rel)
    local parts = {}
    for part in tostring(rel or ""):gmatch("[^/]+") do
        parts[#parts + 1] = part
    end
    local current = root
    for i = 1, #parts - 1 do
        current = FS.path_join(current, parts[i])
        if FS.exists(current) and not FS.isDir(current) then
            FS.delete(current)
            return
        end
    end
    local target = FS.path_join(root, rel)
    if FS.isDir(target) then
        FS.delete_recursive(target)
    end
end

return FS
