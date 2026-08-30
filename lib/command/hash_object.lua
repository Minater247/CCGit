local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local HashObject = {}

function HashObject.run(args, cwd)
    cwd = Path.resolve_local(cwd)
    local _, git_dir = Path.find_repo(cwd)
    local write = false
    local kind = "blob"
    local stdin = false
    local stdin_paths = false
    local paths = {}
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "-w" then
            write = true
        elseif arg == "--stdin" then
            stdin = true
        elseif arg == "--stdin-paths" then
            stdin_paths = true
        elseif arg == "-t" then
            kind = args[i + 1] or kind
            i = i + 1
        elseif arg:sub(1, 1) ~= "-" then
            paths[#paths + 1] = arg
        end
        i = i + 1
    end
    local function emit(content)
        local oid = Objects.object_oid(kind, content)
        if write then
            if not git_dir then
                _, git_dir = Path.require_repo(cwd)
            end
            Objects.write_loose_known(git_dir, oid, kind, content)
        end
        print(oid)
    end
    if stdin then
        emit(io.read("*a") or "")
    end
    if stdin_paths then
        for _, path in ipairs(Util.split_lines(io.read("*a") or "")) do
            if path ~= "" then
                emit(FS.read_file(Path.resolve_from(cwd, path)))
            end
        end
    end
    for _, path in ipairs(paths) do
        emit(FS.read_file(Path.resolve_from(cwd, path)))
    end
    if not stdin and not stdin_paths and #paths == 0 then
        error("usage: git hash-object [-w] [--stdin] <file>...")
    end
end

function HashObject.cli(argv, env)
    HashObject.run(argv, env.cwd)
end

return HashObject
