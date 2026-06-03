local ConfigStore = loadModule("lib.config_store")
local Path = loadModule("lib.path")
local URL = loadModule("lib.url")
local Util = loadModule("lib.util")

local Remote = {}

function Remote.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    if args[1] == "add" then
        if not args[2] or not args[3] then
            error("usage: git remote add <name> <url>")
        end
        ConfigStore.set_remote(git_dir, args[2], URL.normalize_clone(args[3]))
        return
    end
    if args[1] == "remove" or args[1] == "rm" then
        if not args[2] then
            error("usage: git remote remove <name>")
        end
        ConfigStore.remove_remote(git_dir, args[2])
        return
    end
    local verbose = args[1] == "-v" or args[1] == "--verbose"
    local seen = {}
    for _, line in ipairs(Util.split_lines(ConfigStore.read(git_dir))) do
        local name = line:match('^%[remote "([^"]+)"%]')
        if name then
            seen[#seen + 1] = name
        end
    end
    table.sort(seen)
    for _, name in ipairs(seen) do
        if verbose then
            local url = ConfigStore.remote_url(git_dir, name) or ""
            print(name .. "\t" .. url .. " (fetch)")
            print(name .. "\t" .. url .. " (push)")
        else
            print(name)
        end
    end
end

function Remote.cli(argv, env)
    return Remote.run(argv, env.cwd)
end

return Remote
