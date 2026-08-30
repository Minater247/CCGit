local FS = loadModule("lib.fs")
local Util = loadModule("lib.util")

local Path = {}

function Path.resolve_local(path)
    if tostring(path or ".") == "." or path == shell.dir() then
        return shell.resolve(".")
    end
    return shell.resolve(path)
end

function Path.resolve_from(cwd, path)
    if cwd == shell.dir() then
        return shell.resolve(path)
    end
    if tostring(path or ""):sub(1, 1) == "/" then
        return Util.normalize_path(path)
    end
    return Util.normalize_path(FS.path_join(cwd, path))
end

function Path.relpath(from, to)
    from = Util.normalize_path(from)
    to = Util.normalize_path(to)
    local function relative(a, b)
        if a == b then
            return "."
        end
        if a ~= "" and b:sub(1, #a + 1) == a .. "/" then
            return b:sub(#a + 2)
        end
    end
    local rel = relative(from, to)
    if rel then
        return rel
    end
    local rootless_from = from:gsub("^/", "")
    local rootless_to = to:gsub("^/", "")
    rel = relative(rootless_from, rootless_to)
    if rel then
        return rel
    end
    error("path is outside repository: " .. tostring(to))
end

function Path.resolve_inside(root, path)
    local normalized_root = Util.normalize_path(root)
    local joined = tostring(path or "")
    if joined:sub(1, 1) ~= "/" then
        joined = FS.path_join(normalized_root, joined)
    end
    local resolved = Util.normalize_path(joined)
    if resolved ~= normalized_root and resolved:sub(1, #normalized_root + 1) ~= normalized_root .. "/" then
        error("fatal: '" .. tostring(path) .. "' is outside repository at '" .. normalized_root .. "'", 0)
    end
    return resolved
end

function Path.assert_inside(root, path)
    Path.resolve_inside(root, path)
    return path
end

function Path.find_repo(start)
    start = Path.resolve_local(start or ".")
    if start == "" then
        start = "."
    end
    local cur = start
    while true do
        if FS.exists(FS.path_join(cur, ".git", "HEAD")) then
            return cur, FS.path_join(cur, ".git")
        end
        local parent = FS.getDir(cur)
        if parent == cur or parent == "" or parent == "." then
            return nil
        end
        cur = parent
    end
end

function Path.not_repo_message()
    return "fatal: not a git repository (or any of the parent directories): .git"
end

function Path.require_repo(start)
    local repo, git_dir = Path.find_repo(start)
    if not repo then
        error(Path.not_repo_message(), 0)
    end
    return repo, git_dir
end

return Path
