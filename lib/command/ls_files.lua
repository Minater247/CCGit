local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Worktree = loadModule("lib.worktree")
local WorktreeState = loadModule("lib.worktree_state")

local LsFiles = {}

local function list_all_files(root, prefix, out)
    for _, name in ipairs(FS.list(FS.path_join(root, prefix))) do
        if not (prefix == "" and (name == ".git" or name == "rom")) then
            local rel = prefix == "" and name or (prefix .. "/" .. name)
            local full = FS.path_join(root, rel)
            if FS.isDir(full) then
                list_all_files(root, rel, out)
            else
                out[#out + 1] = rel
            end
        end
    end
end

local function matches_pathspec(path, pathspecs)
    if #pathspecs == 0 then
        return true
    end
    for _, spec in ipairs(pathspecs) do
        if path == spec or path:sub(1, #spec + 1) == spec .. "/" then
            return true
        end
    end
    return false
end

local function flag_for_entry(entry)
    if entry.skip_worktree then
        return "S"
    elseif entry.assume_unchanged then
        return "h"
    end
    return "H"
end

function LsFiles.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local stage = false
    local verbose = false
    local deleted = false
    local modified = false
    local others = false
    local ignored = false
    local exclude_standard = false
    local pathspecs = {}
    for _, arg in ipairs(args) do
        if arg == "-s" or arg == "--stage" then
            stage = true
        elseif arg == "-v" then
            verbose = true
        elseif arg == "-d" or arg == "--deleted" then
            deleted = true
        elseif arg == "-m" or arg == "--modified" then
            modified = true
        elseif arg == "-o" or arg == "--others" then
            others = true
        elseif arg == "-i" or arg == "--ignored" then
            ignored = true
        elseif arg == "--exclude-standard" then
            exclude_standard = true
        elseif arg == "--" then
        elseif arg:sub(1, 1) ~= "-" then
            pathspecs[#pathspecs + 1] = Path.relpath(repo, Path.resolve_from(cwd, arg))
        end
    end
    local index = Objects.read_index(git_dir)
    local select_worktree = deleted or modified or others or ignored
    local rows = {}
    if not select_worktree or deleted or modified then
        local index_modified = WorktreeState.index_modified(git_dir)
        for p, entry in pairs(index) do
            if matches_pathspec(p, pathspecs) then
                if not select_worktree then
                    rows[#rows + 1] = { path = p, mode = entry.mode, oid = entry.oid, flag = flag_for_entry(entry) }
                else
                    local state = WorktreeState.state(repo, p, entry, index_modified)
                    if deleted and state == "deleted" then
                        rows[#rows + 1] = { path = p }
                    elseif modified then
                        local changed = state == "modified" or (state == "check" and WorktreeState.oid(repo, p) ~= entry.oid)
                        if changed then
                            rows[#rows + 1] = { path = p }
                        end
                    end
                end
            end
        end
    end
    if others or ignored then
        local files = {}
        list_all_files(repo, "", files)
        for _, p in ipairs(files) do
            if not index[p] and matches_pathspec(p, pathspecs) then
                local is_ignored = Worktree.ignore_match(repo, git_dir, p)
                if ignored then
                    if is_ignored then
                        rows[#rows + 1] = { path = p }
                    end
                elseif others and (not exclude_standard or not is_ignored) then
                    rows[#rows + 1] = { path = p }
                end
            end
        end
    end
    table.sort(rows, function(a, b) return a.path < b.path end)
    for _, row in ipairs(rows) do
        if stage then
            print(string.format("%s %s 0\t%s", row.mode, row.oid, row.path))
        elseif verbose then
            print(row.flag .. " " .. row.path)
        else
            print(row.path)
        end
    end
end

function LsFiles.cli(argv, env)
    LsFiles.run(argv, env.cwd)
end

return LsFiles
