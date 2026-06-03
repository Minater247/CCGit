local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Pattern = loadModule("lib.pattern")
local Refs = loadModule("lib.refs")

local PackRefs = {}

local function ref_matches_any(ref, patterns)
    if #patterns == 0 then
        return false
    end
    for _, pattern in ipairs(patterns) do
        if ref:match(Pattern.glob_to_pattern(pattern)) then
            return true
        end
    end
    return false
end

function PackRefs.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local all = false
    local no_prune = false
    local includes = {}
    local excludes = {}
    local i = 1
    while i <= #(args or {}) do
        local arg = args[i]
        if arg == "--all" then
            all = true
        elseif arg == "--no-prune" then
            no_prune = true
        elseif arg == "--auto" then
            all = true
        elseif arg == "--include" then
            includes[#includes + 1] = args[i + 1]
            i = i + 1
        elseif arg:match("^%-%-include=") then
            includes[#includes + 1] = arg:match("=(.+)$")
        elseif arg == "--exclude" then
            excludes[#excludes + 1] = args[i + 1]
            i = i + 1
        elseif arg:match("^%-%-exclude=") then
            excludes[#excludes + 1] = arg:match("=(.+)$")
        elseif arg == "--no-include" then
            includes = {}
        elseif arg == "--no-exclude" then
            excludes = {}
        end
        i = i + 1
    end
    local packed = Refs.read_packed(git_dir)
    local to_pack = {}
    for _, ref in ipairs(Refs.collect(git_dir)) do
        local pack = packed[ref.name] ~= nil
            or (all and ref.name:match("^refs/"))
            or (#includes == 0 and ref.name:match("^refs/tags/") ~= nil)
            or ref_matches_any(ref.name, includes)
        if ref_matches_any(ref.name, excludes) then
            pack = false
        end
        if pack and not ref.name:match("^refs/stash$") then
            to_pack[ref.name] = ref.oid
        end
    end
    local rows = { "# pack-refs with: peeled fully-peeled sorted \n" }
    local names = {}
    for ref in pairs(to_pack) do names[#names + 1] = ref end
    table.sort(names)
    for _, ref in ipairs(names) do
        rows[#rows + 1] = to_pack[ref] .. " " .. ref .. "\n"
    end
    FS.write_file(FS.path_join(git_dir, "packed-refs"), table.concat(rows))
    if not no_prune then
        for _, ref in ipairs(names) do
            FS.delete(FS.path_join(git_dir, ref))
        end
    end
end

function PackRefs.cli(argv, env)
    PackRefs.run(argv, env.cwd)
end

return PackRefs
