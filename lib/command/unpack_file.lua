local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local UnpackFile = {}

function UnpackFile.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd or ".")
    local oid = Revision.resolve(git_dir, args and args[1])
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "blob" then
        error(oid .. " is not a blob")
    end
    local name = ".merge_file_" .. oid:sub(1, 10)
    local path = FS.path_join(repo, name)
    local suffix = 0
    while FS.exists(path) do
        suffix = suffix + 1
        name = ".merge_file_" .. oid:sub(1, 8) .. tostring(suffix)
        path = FS.path_join(repo, name)
    end
    FS.write_file(path, content)
    print(name)
end

function UnpackFile.cli(argv, env)
    UnpackFile.run(argv, env.cwd)
end

return UnpackFile
