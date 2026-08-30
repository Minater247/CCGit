local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")

local Mv = {}

local function move_one(repo, git_dir, index, src, dest, force)
    local src_full = FS.path_join(repo, src)
    local dest_full = FS.path_join(repo, dest)
    if not FS.exists(src_full) then
        error("fatal: bad source, source=" .. src .. ", destination=" .. dest, 0)
    end
    if not index[src] then
        error("fatal: not under version control, source=" .. src .. ", destination=" .. dest, 0)
    end
    if FS.exists(dest_full) and not force then
        error("fatal: destination exists, source=" .. src .. ", destination=" .. dest, 0)
    end
    return {
        src = src,
        dest = dest,
        src_full = src_full,
        dest_full = dest_full,
    }
end

function Mv.run(args, cwd)
    cwd = Path.resolve_local(cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local force = false
    local dry_run = false
    local values = {}
    for _, arg in ipairs(args) do
        if arg == "-f" or arg == "--force" then
            force = true
        elseif arg == "-n" or arg == "--dry-run" then
            dry_run = true
        elseif arg:match("^%-[A-Za-z]+$") then
            if arg:find("f", 1, true) then force = true end
            if arg:find("n", 1, true) then dry_run = true end
        elseif arg:sub(1, 1) ~= "-" then
            values[#values + 1] = arg
        end
    end
    if #values < 2 then
        error("usage: git mv <source>... <destination>")
    end

    local index = Objects.read_index(git_dir)
    local raw_dest = values[#values]
    local dest = Path.relpath(repo, Path.resolve_from(cwd, raw_dest))
    local dest_full = FS.path_join(repo, dest)
    local dest_is_dir = FS.isDir(dest_full)

    if #values > 2 and not dest_is_dir then
        error("fatal: destination '" .. raw_dest .. "' is not a directory", 0)
    end

    local moves = {}
    for i = 1, #values - 1 do
        local src = Path.relpath(repo, Path.resolve_from(cwd, values[i]))
        local target = dest
        if dest_is_dir then
            target = dest == "" and FS.getName(src) or (dest .. "/" .. FS.getName(src))
        end
        if target == src then
            error("fatal: can not move directory into itself, source=" .. src .. ", destination=" .. target, 0)
        end
        moves[#moves + 1] = move_one(repo, git_dir, index, src, target, force)
    end

    if dry_run then
        for _, move in ipairs(moves) do
            print("Checking rename of '" .. move.src .. "' to '" .. move.dest .. "'")
            print("Renaming " .. move.src .. " to " .. move.dest)
        end
        return
    end

    for _, move in ipairs(moves) do
        FS.write_file(move.dest_full, FS.read_file(move.src_full))
        FS.delete(move.src_full)
        FS.prune_empty_dirs(repo, move.src)
        local entry = index[move.src]
        index[move.dest] = entry
        entry._refresh_stat = true
        index[move.src] = nil
    end
    Objects.write_index(git_dir, index, repo)
end

function Mv.cli(argv, env)
    return Mv.run(argv, env.cwd)
end

return Mv
