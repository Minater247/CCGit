local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")
local WorktreeState = loadModule("lib.worktree_state")

local Reset = {}

local function report_unstaged(repo, git_dir, index)
    local unstaged = {}
    local index_modified = WorktreeState.index_modified(git_dir)
    for path, entry in pairs(index) do
        if (entry.stage or 0) == 0 and WorktreeState.changed(repo, path, entry, index_modified) then
            unstaged[#unstaged + 1] = path
        end
    end
    if #unstaged > 0 then
        table.sort(unstaged)
        print("Unstaged changes after reset:")
        for _, path in ipairs(unstaged) do
            print("M\t" .. path)
        end
    end
end

function Reset.names_a_path(repo, git_dir, cwd, arg)
    local ok, rel = pcall(function()
        return Path.relpath(repo, Path.resolve_from(cwd, arg))
    end)
    if not ok then
        return false
    end
    if FS.exists(FS.path_join(repo, rel)) then
        return true
    end
    local prefix = rel .. "/"
    for indexed in pairs(Objects.read_index(git_dir)) do
        if indexed == rel or indexed:sub(1, #prefix) == prefix then
            return true
        end
    end
    return false
end

function Reset.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local mode = "mixed"
    local rev = "HEAD"
    local paths = {}
    local path_mode = false
    for _, arg in ipairs(args) do
        if path_mode then
            paths[#paths + 1] = arg
        elseif arg == "--" then
            path_mode = true
        elseif arg == "--hard" then
            mode = "hard"
        elseif arg == "--soft" then
            mode = "soft"
        elseif arg == "--mixed" then
            mode = "mixed"
        elseif arg:sub(1, 1) ~= "-" then
            if #paths > 0 then
                paths[#paths + 1] = arg
            else
                local ok = pcall(function()
                    Revision.resolve(git_dir, arg)
                end)
                if ok then
                    rev = arg
                elseif Reset.names_a_path(repo, git_dir, cwd, arg) then
                    paths[#paths + 1] = arg
                else
                    error("fatal: ambiguous argument '" .. arg ..
                        "': unknown revision or path not in the working tree.", 0)
                end
            end
        end
    end

    if #paths > 0 then
        local index = Objects.read_index(git_dir)
        local tree_oid = Revision.resolve_tree(git_dir, rev)
        local unstaged = {}
        for _, path in ipairs(paths) do
            local rel = Path.relpath(repo, Path.resolve_from(cwd, path))
            local entry = Tree.lookup(git_dir, tree_oid, rel)
            if entry then
                index[rel] = { mode = entry.mode, oid = entry.oid }
            else
                index[rel] = nil
            end
            local changed = index[rel] and WorktreeState.changed(repo, rel, index[rel], WorktreeState.index_modified(git_dir))
            if changed then
                unstaged[#unstaged + 1] = rel
            end
        end
        Objects.write_index(git_dir, index, repo)
        if #unstaged > 0 then
            print("Unstaged changes after reset:")
            table.sort(unstaged)
            for _, path in ipairs(unstaged) do
                print("M\t" .. path)
            end
        end
        return
    end

    local oid = Revision.resolve_commit(git_dir, rev)
    if mode == "hard" then
        Objects.checkout_commit(repo, oid, nil, { force = true })
    elseif mode == "mixed" then
        local index = Tree.commit_index(git_dir, oid)
        for _, entry in pairs(index) do
            entry._refresh_stat = true
        end
        Objects.write_index(git_dir, index, repo)
        Refs.update_head(git_dir, oid, "reset: moving to " .. rev)
        print("HEAD is now at " .. oid:sub(1, 7))
        report_unstaged(repo, git_dir, index)
        return
    end
    Refs.update_head(git_dir, oid, "reset: moving to " .. rev)
    print("HEAD is now at " .. oid:sub(1, 7))
end

function Reset.cli(argv, env)
    return Reset.run(argv, env.cwd)
end

return Reset
