local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")

local UpdateServerInfo = {}

function UpdateServerInfo.run(_, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local ref_rows = {}
    for _, ref in ipairs(Refs.collect(git_dir)) do
        ref_rows[#ref_rows + 1] = ref.oid .. "\t" .. ref.name
    end
    table.sort(ref_rows)
    FS.write_file(FS.path_join(git_dir, "info", "refs"), table.concat(ref_rows, "\n") .. (#ref_rows > 0 and "\n" or ""))
    local pack_rows = {}
    local pack_dir = FS.path_join(git_dir, "objects", "pack")
    if FS.exists(pack_dir) then
        for _, name in ipairs(FS.list(pack_dir)) do
            if name:match("%.pack$") then
                pack_rows[#pack_rows + 1] = "P " .. name
            end
        end
    end
    table.sort(pack_rows)
    FS.write_file(FS.path_join(git_dir, "objects", "info", "packs"), table.concat(pack_rows, "\n") .. "\n")
end

function UpdateServerInfo.cli(argv, env)
    UpdateServerInfo.run(argv, env.cwd)
end

return UpdateServerInfo
