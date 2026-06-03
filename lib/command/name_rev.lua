local Naming = loadModule("lib.naming")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local NameRev = {}

function NameRev.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local tags_only = false
    local name_only = false
    local all = false
    local always = false
    local revs = {}
    for _, arg in ipairs(args or {}) do
        if arg == "--tags" then
            tags_only = true
        elseif arg == "--name-only" then
            name_only = true
        elseif arg == "--all" then
            all = true
        elseif arg == "--always" then
            always = true
        elseif arg == "--annotate-stdin" or arg == "--stdin" then
            error("unsupported name-rev option: " .. arg)
        elseif arg:match("^%-%-refs=") or arg:match("^%-%-exclude=") then
            error("unsupported name-rev option: " .. arg)
        elseif arg:sub(1, 1) ~= "-" then
            revs[#revs + 1] = arg
        end
    end
    if all then
        local seen = {}
        for _, ref in ipairs(Refs.collect(git_dir)) do
            local oid = ref.oid
            while oid and oid ~= "" and not seen[oid] do
                seen[oid] = true
                local name = Naming.name_for_commit(git_dir, oid, tags_only, always)
                if name_only then print(name) else print(oid .. " " .. name) end
                local ok, kind, content = pcall(Objects.read_loose, git_dir, oid)
                oid = ok and kind == "commit" and Objects.parse_commit(content).parents[1] or nil
            end
        end
        return
    end
    if #revs == 0 then
        error("usage: git name-rev [--tags] [--name-only] <commit>...")
    end
    for _, rev in ipairs(revs) do
        local oid = Revision.resolve(git_dir, rev)
        local name = Naming.name_for_commit(git_dir, oid, tags_only, always)
        if name_only then
            print(name)
        else
            print(oid .. " " .. name)
        end
    end
end

function NameRev.cli(argv, env)
    NameRev.run(argv, env.cwd)
end

return NameRev
