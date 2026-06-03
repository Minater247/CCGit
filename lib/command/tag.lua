local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local Tag = {}

function Tag.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    if args[1] == "-d" then
        for i = 2, #args do
            local path = FS.path_join(git_dir, "refs", "tags", args[i])
            if not FS.exists(path) and not Refs.read_packed(git_dir)["refs/tags/" .. args[i]] then
                error("error: tag '" .. args[i] .. "' not found.", 0)
            end
            FS.delete(FS.path_join(git_dir, "refs", "tags", args[i]))
            print("Deleted tag '" .. args[i] .. "'")
        end
        return
    end
    if #args == 0 or args[1] == "-l" or args[1] == "--list" then
        local dir = FS.path_join(git_dir, "refs", "tags")
        if FS.exists(dir) then
            for _, name in ipairs(FS.list(dir)) do
                print(name)
            end
        end
        return
    end
    local name = args[1]
    local target = Revision.resolve(git_dir, args[2] or "HEAD")
    Refs.write(git_dir, "refs/tags/" .. name, target, "tag: Created from " .. (args[2] or "HEAD"))
end

function Tag.cli(argv, env)
    Tag.run(argv, env.cwd)
end

return Tag
