local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Worktree = loadModule("lib.worktree")

local Add = {}

function Add.run(paths, cwd)
    cwd = Path.resolve_local(cwd or ".")
    local repo, git_dir = Path.require_repo(cwd)
    local index = Objects.read_index(git_dir)
    if #paths == 0 then
        paths = { "." }
    end
    for _, p in ipairs(paths) do
        if p == "-A" or p == "--all" then
            Worktree.add_path(repo, git_dir, index, ".")
        else
            Worktree.add_path(repo, git_dir, index, Path.relpath(repo, Path.resolve_from(cwd, p)))
        end
    end
    Objects.write_index(git_dir, index, repo)
end

function Add.cli(argv, env)
    return Add.run(argv, env.cwd)
end

return Add
