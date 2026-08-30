local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Progress = loadModule("lib.progress")
local Util = loadModule("lib.util")

local CheckoutIndex = {}

function CheckoutIndex.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local all = false
    local force = false
    local prefix = ""
    local paths = {}
    for _, arg in ipairs(args) do
        if arg == "-a" or arg == "--all" then
            all = true
        elseif arg == "-f" or arg == "--force" then
            force = true
        elseif arg:match("^%-%-prefix=") then
            prefix = arg:match("=(.*)$") or ""
        elseif arg == "--" then
        elseif arg:sub(1, 1) ~= "-" then
            paths[#paths + 1] = arg
        end
    end
    local index = Objects.read_index(git_dir)
    local selected = {}
    if all then
        for path in pairs(index) do
            selected[#selected + 1] = path
        end
    else
        for _, path in ipairs(paths) do
            selected[#selected + 1] = Util.normalize_path(path)
        end
    end
    table.sort(selected)
    if #selected == 0 then
        error("usage: git checkout-index [-a] [-f] [--prefix=<prefix>] [--] <file>...")
    end
    local writes = {}
    for _, path in ipairs(selected) do
        local entry = index[path]
        if not entry then
            error("git checkout-index: " .. path .. " is not in the cache", 0)
        end
        local dest = Path.resolve_inside(repo, prefix .. path)
        if FS.exists(dest) and not force then
            error(dest .. " already exists")
        end
        local kind, content = Objects.read_loose(git_dir, entry.oid)
        if kind ~= "blob" then
            error(path .. " is not a blob")
        end
        writes[#writes + 1] = { dest = dest, content = content }
    end
    for _, item in ipairs(writes) do
        FS.write_file(item.dest, item.content)
        Progress.maybe(CheckoutIndex)
    end
end

function CheckoutIndex.cli(argv, env)
    CheckoutIndex.run(argv, env.cwd)
end

return CheckoutIndex
