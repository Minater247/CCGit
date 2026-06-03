local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local RevList = {}

function RevList.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local limit
    local starts = {}
    local all = false
    local i = 1
    while i <= #(args or {}) do
        local arg = args[i]
        if arg == "--all" then
            all = true
        elseif arg == "-n" or arg == "--max-count" then
            limit = tonumber(args[i + 1])
            i = i + 1
        elseif arg:match("^%-n%d+$") then
            limit = tonumber(arg:sub(3))
        elseif arg:match("^%-%-max%-count=") then
            limit = tonumber(arg:match("=(%d+)$"))
        elseif arg:sub(1, 1) ~= "-" then
            starts[#starts + 1] = Revision.resolve(git_dir, arg)
        end
        i = i + 1
    end
    if all then
        for _, ref in ipairs(Refs.collect(git_dir)) do
            starts[#starts + 1] = ref.oid
        end
    end
    if #starts == 0 then
        starts[1] = Revision.resolve(git_dir, "HEAD")
    end
    local seen = {}
    local shown = 0
    local function walk(oid)
        if not oid or oid == "" or seen[oid] or (limit and shown >= limit) then
            return
        end
        seen[oid] = true
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "commit" then
            return
        end
        print(oid)
        shown = shown + 1
        for _, parent in ipairs(Objects.parse_commit(content).parents) do
            walk(parent)
        end
    end
    for _, oid in ipairs(starts) do
        walk(oid)
    end
end

function RevList.cli(argv, env)
    RevList.run(argv, env.cwd)
end

return RevList
