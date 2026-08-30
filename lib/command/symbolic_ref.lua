local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Util = loadModule("lib.util")

local SymbolicRef = {}

function SymbolicRef.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local quiet = false
    local delete = false
    local short = false
    local message
    local values = {}
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "-q" or arg == "--quiet" then
            quiet = true
        elseif arg == "-d" or arg == "--delete" then
            delete = true
        elseif arg == "--short" then
            short = true
        elseif arg == "-m" then
            message = args[i + 1]
            i = i + 1
        elseif arg:sub(1, 1) ~= "-" then
            values[#values + 1] = arg
        end
        i = i + 1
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
        local old_oid = name == "HEAD" and Refs.head_oid(git_dir) or Refs.read(git_dir, name)
        FS.write_file(path, "ref: " .. values[2] .. "\n")
        if message and name == "HEAD" then
            local new_oid = Refs.head_oid(git_dir)
            if old_oid and old_oid ~= "" and new_oid and new_oid ~= "" then
                Refs.append_reflog(git_dir, "HEAD", old_oid, new_oid, message)
            end
        end
        return
    end
    local content = Util.trim_newline(FS.read_file(path))
    local ref = content:match("^ref: (.+)$")
    if ref then
        if short then
            ref = ref:gsub("^refs/heads/", ""):gsub("^refs/tags/", ""):gsub("^refs/remotes/", "")
        end
        print(ref)
    elseif not quiet then
        error("ref " .. name .. " is not a symbolic ref")
    end
end

function SymbolicRef.cli(argv, env)
    SymbolicRef.run(argv, env.cwd)
end

return SymbolicRef
