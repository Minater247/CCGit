local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local UpdateRef = {}

function UpdateRef.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local delete = args[1] == "-d"
    if delete then
        local ref = args[2]
        if not ref then error("update-ref -d requires a ref") end
        Refs.assert_name(ref)
        Refs.delete(git_dir, ref)
        return
    end
    local ref, rev = args[1], args[2]
    if not ref or not rev then
        error("usage: git update-ref <ref> <new-value>")
    end
    Refs.assert_name(ref)
    FS.write_file(FS.path_join(git_dir, ref), Revision.resolve(git_dir, rev) .. "\n")
end

function UpdateRef.cli(argv, env)
    UpdateRef.run(argv, env.cwd)
end

return UpdateRef
