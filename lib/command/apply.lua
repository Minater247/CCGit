local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Patch = loadModule("lib.patch")
local Path = loadModule("lib.path")

local Apply = {}

local function content_from_index(git_dir, index, path)
    local entry = index[path]
    if not entry then
        return ""
    end
    local kind, content = Objects.read_loose(git_dir, entry.oid)
    if kind ~= "blob" then
        error(path .. " is not a blob")
    end
    return content
end

function Apply.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local check = false
    local cached = false
    local update_index = false
    local reverse = false
    local patch_paths = {}
    for _, arg in ipairs(args) do
        if arg == "--check" then
            check = true
        elseif arg == "--cached" then
            cached = true
        elseif arg == "--index" then
            update_index = true
        elseif arg == "-R" or arg == "--reverse" then
            reverse = true
        elseif arg == "--3way" or arg == "--reject" or arg == "--whitespace=fix" then
            error("unsupported apply option: " .. arg)
        elseif arg:sub(1, 1) ~= "-" then
            patch_paths[#patch_paths + 1] = arg
        end
    end
    local data = ""
    if #patch_paths > 0 then
        local chunks = {}
        for _, path in ipairs(patch_paths) do
            chunks[#chunks + 1] = FS.read_file(Path.resolve_from(cwd, path))
        end
        data = table.concat(chunks, "\n")
    else
        data = io.read("*a") or ""
    end
    local patches = Patch.parse_apply(data)
    local index = Objects.read_index(git_dir)
    local new_index = {}
    for path, entry in pairs(index) do
        new_index[path] = {
            mode = entry.mode,
            oid = entry.oid,
            size = entry.size,
            assume_unchanged = entry.assume_unchanged,
            skip_worktree = entry.skip_worktree,
            fsmonitor_valid = entry.fsmonitor_valid,
        }
    end
    local writes = {}
    for _, patch in ipairs(patches) do
        local path = reverse and patch.old_path or patch.new_path
        local delete_file = (reverse and patch.new_file) or ((not reverse) and patch.deleted_file)
        if delete_file then
            path = reverse and patch.old_path or patch.old_path
        end
        local old_content
        if cached then
            old_content = content_from_index(git_dir, index, path)
        else
            local full = FS.path_join(repo, path)
            old_content = FS.exists(full) and FS.read_file(full) or ""
        end
        local new_content = Patch.apply_hunks(old_content, patch, reverse, Apply)
        Path.resolve_inside(repo, path)
        writes[#writes + 1] = { path = path, content = new_content, delete = delete_file }
    end
    if check then
        return
    end
    for _, item in ipairs(writes) do
        if not cached then
            local full = FS.path_join(repo, item.path)
            if item.delete then
                if FS.exists(full) then FS.delete(full) end
            else
                FS.write_file(full, item.content)
            end
        end
        if cached or update_index then
            if item.delete then
                new_index[item.path] = nil
            else
                local oid = Objects.write_loose(git_dir, "blob", item.content)
                local previous = index[item.path]
                new_index[item.path] = {
                    mode = (previous and previous.mode) or "100644",
                    oid = oid,
                    size = #item.content,
                    _refresh_stat = not cached,
                }
            end
        end
    end
    if cached or update_index then
        Objects.write_index(git_dir, new_index, repo)
    end
end

function Apply.cli(argv, env)
    Apply.run(argv, env.cwd)
end

return Apply
