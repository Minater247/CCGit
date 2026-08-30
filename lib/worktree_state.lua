local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")

local WorktreeState = {}

local function stat_mtime(attrs)
    local modified = attrs.modified or 0
    return math.floor(modified / 1000), math.floor(((modified % 1000) * 1000000) / 1000000), modified
end

local function entry_mtime(entry)
    return entry.mtime, math.floor((entry.mtime_nsec or 0) / 1000000)
end

local function entry_ctime(entry)
    return entry.ctime, math.floor((entry.ctime_nsec or 0) / 1000000)
end

local function missing_stat(entry)
    return (entry.ctime or 0) == 0
        and (entry.ctime_nsec or 0) == 0
        and (entry.mtime or 0) == 0
        and (entry.mtime_nsec or 0) == 0
        and (entry.size or 0) == 0
end

function WorktreeState.index_modified(git_dir)
    local path = FS.path_join(git_dir, "index")
    if not FS.exists(path) then
        return nil
    end
    return FS.attributes(path).modified or 0
end

function WorktreeState.state(repo, path, entry, index_modified)
    local full = FS.path_join(repo, path)
    if not FS.exists(full) or FS.isDir(full) then
        return "deleted"
    end
    local attrs = FS.attributes(full)
    if entry.size and entry.size ~= (attrs.size or 0) then
        if missing_stat(entry) then
            return "check"
        end
        return "modified"
    end
    if not entry.mtime then
        return "check"
    end
    local mtime, mtime_ms, modified = stat_mtime(attrs)
    local comparable_ms = (entry.mtime_nsec or 0) % 1000000 == 0
    local entry_sec, entry_ms = entry_mtime(entry)
    local same_mtime = entry_sec == mtime and (not comparable_ms or entry_ms == mtime_ms)
    if not same_mtime then
        return "check"
    end
    if entry.ctime and attrs.created then
        local ctime, ctime_ms = math.floor(attrs.created / 1000), math.floor(((attrs.created % 1000) * 1000000) / 1000000)
        local comparable_ctime_ms = (entry.ctime_nsec or 0) % 1000000 == 0
        local entry_ctime_sec, entry_ctime_ms = entry_ctime(entry)
        if entry_ctime_sec ~= ctime or (comparable_ctime_ms and entry_ctime_ms ~= ctime_ms) then
            return "check"
        end
    end
    if index_modified and modified > index_modified then
        return "check"
    elseif index_modified and modified == index_modified then
        return "check"
    elseif index_modified and modified < index_modified and index_modified - modified < 2000 then
        return "check"
    elseif index_modified and math.floor(index_modified / 1000) == mtime then
        return "check"
    end
    return "clean"
end

function WorktreeState.oid(repo, path)
    return Objects.object_oid("blob", FS.read_file(FS.path_join(repo, path)))
end

function WorktreeState.content(repo, path)
    return FS.read_file(FS.path_join(repo, path))
end

function WorktreeState.changed(repo, path, entry, index_modified)
    local state = WorktreeState.state(repo, path, entry, index_modified)
    if state == "deleted" then
        return true, state
    end
    if state == "modified" then
        return true, state
    end
    if state == "check" then
        return WorktreeState.oid(repo, path) ~= entry.oid, state
    end
    return false, state
end

return WorktreeState
