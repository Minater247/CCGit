local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")

local CountObjects = {}

function CountObjects.run(cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local count = 0
    local size = 0
    local obj_root = FS.path_join(git_dir, "objects")
    for _, dir in ipairs(FS.list(obj_root)) do
        if dir:match("^%x%x$") then
            for _, name in ipairs(FS.list(FS.path_join(obj_root, dir))) do
                count = count + 1
                size = size + #FS.read_file(FS.path_join(obj_root, dir, name))
            end
        end
    end
    print(tostring(count) .. " objects, " .. tostring(math.floor((size + 1023) / 1024)) .. " kilobytes")
end

function CountObjects.cli(_, env)
    return CountObjects.run(env.cwd)
end

return CountObjects
