local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")

local Rm = {}

function Rm.run(args, cwd)
    cwd = Path.resolve_local(cwd or ".")
    local repo, git_dir = Path.require_repo(cwd)
    local cached = false
    local paths = {}
    for _, arg in ipairs(args or {}) do
        if arg == "--cached" then
            cached = true
        elseif arg:sub(1, 1) ~= "-" then
            paths[#paths + 1] = Path.relpath(repo, Path.resolve_from(cwd, arg))
        end
    end
    if #paths == 0 then
        error("usage: git rm [--cached] <file>...")
    end
    local index = Objects.read_index(git_dir)
    for _, path in ipairs(paths) do
        if not index[path] then
            error("fatal: pathspec '" .. path .. "' did not match any files", 0)
        end
        index[path] = nil
        if not cached and FS.exists(FS.path_join(repo, path)) then
            FS.delete(FS.path_join(repo, path))
        end
        print("rm '" .. path .. "'")
    end
    Objects.write_index(git_dir, index, repo)
end

function Rm.cli(argv, env)
    return Rm.run(argv, env.cwd)
end

return Rm
