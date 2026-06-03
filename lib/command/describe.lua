local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Util = loadModule("lib.util")

local Describe = {}

function Describe.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local rev = "HEAD"
    local always = false
    for _, arg in ipairs(args or {}) do
        if arg == "--always" then
            always = true
        elseif arg:sub(1, 1) ~= "-" then
            rev = arg
        end
    end
    local oid = Revision.resolve(git_dir, rev)
    local tags = {}
    local dir = FS.path_join(git_dir, "refs", "tags")
    if FS.exists(dir) then
        for _, name in ipairs(FS.list(dir)) do
            tags[name] = Util.trim_newline(FS.read_file(FS.path_join(dir, name)))
        end
    end
    local best_name
    for name, tag_oid in pairs(tags) do
        if tag_oid == oid and (not best_name or name < best_name) then
            best_name = name
        end
    end
    if best_name then
        print(best_name)
    elseif always then
        print(oid:sub(1, 7))
    else
        error("No names found, cannot describe anything.")
    end
end

function Describe.cli(argv, env)
    return Describe.run(argv, env.cwd)
end

return Describe
