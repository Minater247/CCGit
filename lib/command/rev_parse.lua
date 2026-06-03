local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local RevParse = {}

function RevParse.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local short = false
    local rev = "HEAD"
    for _, arg in ipairs(args or {}) do
        if arg == "--short" then
            short = true
        elseif arg:match("^%-%-short=") then
            short = tonumber(arg:match("=(%d+)$")) or true
        else
            rev = arg
        end
    end
    local oid = Revision.resolve(git_dir, rev)
    if short == true then
        print(oid:sub(1, 7))
    elseif short then
        print(oid:sub(1, short))
    else
        print(oid)
    end
end

function RevParse.cli(argv, env)
    RevParse.run(argv, env.cwd)
end

return RevParse
