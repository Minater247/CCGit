local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local VerifyTag = {}

function VerifyTag.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local tags = {}
    for _, arg in ipairs(args or {}) do
        if arg:sub(1, 1) == "-" then
            error("unsupported verify-tag option: " .. arg)
        else
            tags[#tags + 1] = arg
        end
    end
    if #tags == 0 then
        error("usage: git verify-tag <tag>...")
    end
    for _, rev in ipairs(tags) do
        local oid = Revision.resolve(git_dir, rev)
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "tag" then
            error(oid .. " is not a tag")
        end
        local target = content:match("^object (%x+)")
        local target_type = content:match("\ntype (%S+)\n")
        if not target or not target_type then
            error("invalid tag object " .. oid)
        end
        local actual = Objects.read_loose(git_dir, target)
        if actual ~= target_type then
            error("tag target type mismatch for " .. oid)
        end
    end
end

function VerifyTag.cli(argv, env)
    return VerifyTag.run(argv, env.cwd)
end

return VerifyTag
