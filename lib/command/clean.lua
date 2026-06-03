local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Worktree = loadModule("lib.worktree")

local Clean = {}

function Clean.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd or ".")
    local force = false
    local dry_run = false
    for _, arg in ipairs(args or {}) do
        if arg == "-f" or arg == "--force" then
            force = true
        elseif arg == "-n" or arg == "--dry-run" then
            dry_run = true
        end
    end
    if not force and not dry_run then
        error("fatal: clean.requireForce is true and -f not given: refusing to clean", 0)
    end
    local index = Objects.read_index(git_dir)
    local files = {}
    Worktree.list_files(repo, "", files, nil, { git_dir = git_dir, index = index })
    table.sort(files)
    for _, path in ipairs(files) do
        if not index[path] then
            if dry_run then
                print("Would remove " .. path)
            else
                FS.delete(FS.path_join(repo, path))
                print("Removing " .. path)
            end
        end
    end
end

function Clean.cli(argv, env)
    return Clean.run(argv, env.cwd)
end

return Clean
