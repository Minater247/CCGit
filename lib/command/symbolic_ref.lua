local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local SymbolicRef = {}

function SymbolicRef.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local quiet = false
    local delete = false
    local values = {}
    for _, arg in ipairs(args or {}) do
        if arg == "-q" or arg == "--quiet" then
            quiet = true
        elseif arg == "-d" or arg == "--delete" then
            delete = true
        elseif arg:sub(1, 1) ~= "-" then
            values[#values + 1] = arg
        end
    end
    local name = values[1]
    if not name then
        error("usage: git symbolic-ref <name> [<ref>]")
    end
    local path = FS.path_join(git_dir, name)
    if delete then
        FS.delete(path)
        return
    end
    if values[2] then
        FS.write_file(path, "ref: " .. values[2] .. "\n")
        return
    end
    local content = Util.trim_newline(FS.read_file(path))
    local ref = content:match("^ref: (.+)$")
    if ref then
        print(ref)
    elseif not quiet then
        error("ref " .. name .. " is not a symbolic ref")
    end
end

function SymbolicRef.cli(argv, env)
    SymbolicRef.run(argv, env.cwd)
end

return SymbolicRef
