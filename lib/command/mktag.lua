local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")

local MkTag = {}

function MkTag.run(_, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local data = io.read("*a") or ""
    local object = data:match("^object (%x+)\n")
    local kind = data:match("\ntype (%S+)\n")
    local tag = data:match("\ntag ([^\n]+)\n")
    local tagger = data:match("\ntagger ([^\n]+)\n")
    if not object or not kind or not tag or not tagger then
        error("invalid tag signature file")
    end
    local actual = Objects.read_loose(git_dir, object)
    if actual ~= kind then
        error(object .. " is not a " .. kind)
    end
    print(Objects.write_loose(git_dir, "tag", data))
end

function MkTag.cli(argv, env)
    MkTag.run(argv, env.cwd)
end

return MkTag
