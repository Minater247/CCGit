local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")

local LsFiles = {}

function LsFiles.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local stage = false
    for _, arg in ipairs(args or {}) do
        if arg == "-s" or arg == "--stage" then
            stage = true
        end
    end
    local rows = {}
    for p, entry in pairs(Objects.read_index(git_dir)) do
        rows[#rows + 1] = { path = p, mode = entry.mode, oid = entry.oid }
    end
    table.sort(rows, function(a, b) return a.path < b.path end)
    for _, row in ipairs(rows) do
        if stage then
            print(string.format("%s %s 0\t%s", row.mode, row.oid, row.path))
        else
            print(row.path)
        end
    end
end

function LsFiles.cli(argv, env)
    LsFiles.run(argv, env.cwd)
end

return LsFiles
