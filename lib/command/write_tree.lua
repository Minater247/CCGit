local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Tree = loadModule("lib.tree")

local WriteTree = {}

function WriteTree.run(args, cwd)
    if type(args) == "string" and cwd == nil then
        cwd = args
        args = {}
    end
    local _, git_dir = Path.require_repo(cwd)
    local prefix = ""
    local missing_ok = false
    for _, arg in ipairs(args or {}) do
        if arg == "--missing-ok" then
            missing_ok = true
        elseif arg == "--prefix" then
            error("option '--prefix' requires a value")
        elseif arg:match("^%-%-prefix=") then
            prefix = (arg:match("=(.*)$") or ""):gsub("/+$", "")
        end
    end
    local index = Objects.read_index(git_dir)
    if not missing_ok then
        for path, entry in pairs(index) do
            if prefix == "" or path:sub(1, #prefix + 1) == prefix .. "/" then
                local kind = Objects.read_loose(git_dir, entry.oid)
                if kind ~= "blob" then
                    error(entry.oid .. " is not a blob")
                end
            end
        end
    end
    print(Tree.from_index(git_dir, index, prefix))
end

function WriteTree.cli(argv, env)
    WriteTree.run(argv, env.cwd)
end

return WriteTree
