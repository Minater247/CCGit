local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")

local ForEachRef = {}

function ForEachRef.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local format = "%(objectname) %(refname)"
    local prefixes = {}
    for _, arg in ipairs(args or {}) do
        local fmt = arg:match("^%-%-format=(.+)$")
        if fmt then
            format = fmt
        elseif arg:sub(1, 1) ~= "-" then
            prefixes[#prefixes + 1] = arg
        end
    end
    local function matches(ref)
        if #prefixes == 0 then
            return true
        end
        for _, prefix in ipairs(prefixes) do
            if ref:sub(1, #prefix) == prefix then
                return true
            end
        end
        return false
    end
    for _, ref in ipairs(Refs.collect(git_dir)) do
        if matches(ref.name) then
            local short = ref.name:gsub("^refs/heads/", ""):gsub("^refs/tags/", ""):gsub("^refs/remotes/", "")
            local line = format
                :gsub("%%%((objectname:short)%)", ref.oid:sub(1, 7))
                :gsub("%%%((objectname)%)", ref.oid)
                :gsub("%%%((refname:short)%)", short)
                :gsub("%%%((refname)%)", ref.name)
            print(line)
        end
    end
end

function ForEachRef.cli(argv, env)
    ForEachRef.run(argv, env.cwd)
end

return ForEachRef
