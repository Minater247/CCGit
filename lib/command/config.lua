local ConfigStore = loadModule("lib.config_store")
local Path = loadModule("lib.path")

local Config = {}

function Config.run(args, cwd)
    local global = false
    local list = false
    local get = false
    local values = {}
    for _, arg in ipairs(args or {}) do
        if arg == "--global" then
            global = true
        elseif arg == "--list" or arg == "-l" then
            list = true
        elseif arg == "--get" then
            get = true
        elseif arg:sub(1, 1) ~= "-" then
            values[#values + 1] = arg
        end
    end
    local git_dir
    if not global then
        _, git_dir = Path.require_repo(cwd or ".")
    end
    local path = global and ConfigStore.global_path() or ConfigStore.local_path(git_dir)
    local entries = ConfigStore.parse_entries(ConfigStore.read_path(path))
    if not global and list then
        local combined = {}
        for _, entry in ipairs(ConfigStore.parse_entries(ConfigStore.read_global())) do
            combined[#combined + 1] = entry
        end
        for _, entry in ipairs(entries) do
            combined[#combined + 1] = entry
        end
        entries = combined
    end
    if list then
        for _, entry in ipairs(entries) do
            print(entry.key .. "=" .. entry.value)
        end
        return
    end
    if get or #values == 1 then
        local key = values[1]
        local value
        if global then
            value = ConfigStore.get_from_text(ConfigStore.read_global(), key)
        else
            value = ConfigStore.get(git_dir, key)
        end
        if value ~= nil then
            print(value)
        end
        return
    end
    if #values == 2 then
        ConfigStore.set_path(path, values[1], values[2])
        return
    end
    error("usage: git config [--global] [--list|--get <key>|<key> <value>]")
end

function Config.cli(argv, env)
    return Config.run(argv, env.cwd)
end

return Config
