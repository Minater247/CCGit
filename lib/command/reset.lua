local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")
local WorktreeState = loadModule("lib.worktree_state")

local Reset = {}

function Reset.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local hard = false
    local rev = "HEAD"
    local paths = {}
    local path_mode = false
    for _, arg in ipairs(args) do
        if path_mode then
            paths[#paths + 1] = arg
        elseif arg == "--" then
            path_mode = true
        elseif arg == "--hard" then
            hard = true
        elseif arg:sub(1, 1) ~= "-" then
            if #paths > 0 then
                paths[#paths + 1] = arg
            else
                local ok = pcall(function()
                    Revision.resolve(git_dir, arg)
                end)
                if ok then
                    rev = arg
                else
                    paths[#paths + 1] = arg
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
    local oid = Revision.resolve(git_dir, rev)
    Refs.update_head(git_dir, oid, "reset: moving to " .. rev)
    if hard then
        Objects.checkout_commit(repo, oid, nil, { force = true })
    end
    print("HEAD is now at " .. oid:sub(1, 7))
end

function Reset.cli(argv, env)
    return Reset.run(argv, env.cwd)
end

return Reset
