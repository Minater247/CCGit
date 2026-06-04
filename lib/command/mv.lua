local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")

local Mv = {}

function Mv.run(args, cwd)
    cwd = Path.resolve_local(cwd)
    local repo, git_dir = Path.require_repo(cwd)
    if #args < 2 then
        error("usage: git mv <source> <destination>")
    end
    local src = Path.relpath(repo, Path.resolve_from(cwd, args[1]))
    local dest = Path.relpath(repo, Path.resolve_from(cwd, args[2]))
    local src_full = FS.path_join(repo, src)
    local dest_full = FS.path_join(repo, dest)
    if not FS.exists(src_full) then
        error("fatal: bad source, source=" .. src .. ", destination=" .. dest, 0)
    end
    FS.write_file(dest_full, FS.read_file(src_full))
    FS.delete(src_full)
    local index = Objects.read_index(git_dir)
    if index[src] then
        index[dest] = index[src]
        index[dest]._refresh_stat = true
        index[src] = nil
        Objects.write_index(git_dir, index, repo)
    end
end

function Mv.cli(argv, env)
    return Mv.run(argv, env.cwd)
end

return Mv
