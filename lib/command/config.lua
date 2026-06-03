local ConfigStore = loadModule("lib.config_store")
local Path = loadModule("lib.path")

local Config = {}

local subcommands = {
    list = true,
    get = true,
    set = true,
    unset = true,
    ["rename-section"] = true,
    ["remove-section"] = true,
    edit = true,
}

local value_options = {
    f = true,
    file = true,
    t = true,
    type = true,
    value = true,
    default = true,
    regexp = true,
    url = true,
    comment = true,
}

local function take_option(argv, i, name)
    if i == #argv then
        error("option '--" .. name .. "' requires a value", 0)
    end
    return i + 1, argv[i + 1]
end

local function parse_args(args)
    local opts = {
        includes = false,
        all = false,
        regexp = false,
        fixed_value = false,
        name_only = false,
        show_origin = false,
        show_scope = false,
        show_names = false,
        nul = false,
        append = false,
        values = {},
    }
    local argv = args or {}
    local command
    local i = 1
    if subcommands[argv[1]] then
        command = argv[1]
        i = 2
    end
    while i <= #argv do
        local arg = argv[i]
        if arg == "--" then
            for j = i + 1, #argv do
                opts.values[#opts.values + 1] = argv[j]
            end
            break
        elseif arg == "--global" then
            opts.scope = "global"
        elseif arg == "--local" then
            opts.scope = "local"
        elseif arg == "--no-global" or arg == "--no-local" then
            opts.scope = nil
        elseif arg == "--system" or arg == "--worktree" or arg == "--blob" or arg:match("^%-%-blob=") then
            error("fatal: unsupported config source: " .. arg, 0)
        elseif arg == "-f" or arg == "--file" then
            i, opts.file = take_option(argv, i, "file")
        elseif arg:match("^%-%-file=") then
            opts.file = arg:match("=(.*)$")
        elseif arg == "--list" or arg == "-l" then
            command = "list"
        elseif arg == "--get" then
            command = "get"
        elseif arg == "--get-all" then
            command = "get"
            opts.all = true
        elseif arg == "--get-regexp" then
            command = "get"
            opts.regexp = true
            opts.all = true
        elseif arg == "--get-colorbool" then
            command = "get-colorbool"
        elseif arg == "--add" then
            command = "set"
            opts.append = true
        elseif arg == "--replace-all" then
            command = "set"
            opts.all = true
        elseif arg == "--unset" then
            command = "unset"
        elseif arg == "--unset-all" then
            command = "unset"
            opts.all = true
        elseif arg == "--rename-section" then
            command = "rename-section"
        elseif arg == "--remove-section" then
            command = "remove-section"
        elseif arg == "--includes" then
            opts.includes = true
        elseif arg == "--no-includes" then
            opts.includes = false
        elseif arg == "--all" then
            opts.all = true
        elseif arg == "--regexp" then
            opts.regexp = true
        elseif arg:match("^%-%-regexp=") then
            opts.regexp = true
            opts.values[#opts.values + 1] = arg:match("=(.*)$")
        elseif arg == "--fixed-value" then
            opts.fixed_value = true
        elseif arg == "--name-only" then
            opts.name_only = true
        elseif arg == "--show-origin" then
            opts.show_origin = true
        elseif arg == "--show-scope" then
            opts.show_scope = true
        elseif arg == "--show-names" then
            opts.show_names = true
        elseif arg == "-z" or arg == "--null" then
            opts.nul = true
        elseif arg == "--bool" or arg == "--int" or arg == "--bool-or-int" or arg == "--bool-or-str" or arg == "--path"
            or arg == "--expiry-date" then
            opts.type = arg:sub(3)
        elseif arg == "-t" or arg == "--type" then
            i, opts.type = take_option(argv, i, "type")
        elseif arg:match("^%-%-type=") then
            opts.type = arg:match("=(.*)$")
        elseif arg == "--value" then
            i, opts.value_pattern = take_option(argv, i, "value")
        elseif arg:match("^%-%-value=") then
            opts.value_pattern = arg:match("=(.*)$")
        elseif arg == "--default" then
            i, opts.default = take_option(argv, i, "default")
        elseif arg:match("^%-%-default=") then
            opts.default = arg:match("=(.*)$")
        elseif arg == "--url" then
            i, opts.url = take_option(argv, i, "url")
        elseif arg:match("^%-%-url=") then
            opts.url = arg:match("=(.*)$")
        elseif arg == "--comment" then
            i = i + 1
        elseif arg:match("^%-%-comment=") then
        elseif arg == "--append" then
            opts.append = true
        elseif arg:sub(1, 2) == "--" then
            local name = arg:match("^%-%-([^=]+)")
            if value_options[name] then
                i, opts[name] = take_option(argv, i, name)
            else
                error("unknown option: " .. arg, 0)
            end
        elseif arg:sub(1, 1) == "-" and arg ~= "-" then
            error("unknown option: " .. arg, 0)
        else
            opts.values[#opts.values + 1] = arg
        end
        i = i + 1
    end
    if not command then
        if #opts.values == 2 then
            command = "set"
        elseif #opts.values == 1 then
            command = "get"
        else
            command = "list"
        end
    end
    opts.command = command
    return opts
end

local function resolve_context(cwd, opts, for_write)
    local git_dir
    if opts.file then
        return nil, shell.resolve(opts.file)
    end
    if opts.scope == "global" then
        return nil, ConfigStore.global_path()
    end
    if opts.scope == "local" or for_write then
        _, git_dir = Path.require_repo(cwd or ".")
        return git_dir, ConfigStore.local_path(git_dir)
    end
    local _, found_git_dir = Path.find_repo(cwd or ".")
    return found_git_dir, found_git_dir and ConfigStore.local_path(found_git_dir) or nil
end

local function normalize_bool(value)
    local lower = tostring(value):lower()
    if lower == "true" or lower == "yes" or lower == "on" or lower == "1" then
        return "true"
    end
    if lower == "false" or lower == "no" or lower == "off" or lower == "0" then
        return "false"
    end
    error("fatal: bad boolean config value '" .. tostring(value) .. "'", 0)
end

local function normalize_int(value)
    local number, suffix = tostring(value):match("^([+-]?%d+)([kKmMgG]?)$")
    if not number then
        error("fatal: bad numeric config value '" .. tostring(value) .. "'", 0)
    end
    local n = tonumber(number)
    if suffix == "k" or suffix == "K" then
        n = n * 1024
    elseif suffix == "m" or suffix == "M" then
        n = n * 1024 * 1024
    elseif suffix == "g" or suffix == "G" then
        n = n * 1024 * 1024 * 1024
    end
    return tostring(n)
end

local function normalize_value(value, kind)
    if kind == "bool" then
        return normalize_bool(value)
    elseif kind == "int" then
        return normalize_int(value)
    elseif kind == "bool-or-int" then
        local ok, result = pcall(normalize_bool, value)
        return ok and result or normalize_int(value)
    elseif kind == "path" then
        return shell.resolve(value)
    end
    return value
end

local function entry_matches(entry, opts, key)
    if key then
        if opts.regexp then
            if not entry.key:match(key) then
                return false
            end
        elseif entry.key ~= key then
            return false
        end
    end
    if opts.value_pattern then
        if opts.fixed_value then
            return entry.value == opts.value_pattern
        end
        if opts.value_pattern:match("^[+*?]") then
            error("error: invalid pattern: " .. opts.value_pattern, 0)
        end
        return entry.value:match(opts.value_pattern) ~= nil
    end
    return true
end

local function format_entry(entry, opts, value_only)
    local value = normalize_value(entry.value, opts.type)
    local main
    if opts.name_only then
        main = entry.key
    elseif value_only and not opts.show_names then
        main = value
    else
        main = entry.key .. "=" .. value
    end
    if opts.show_origin then
        main = "file:" .. tostring(entry.source or "") .. "\t" .. main
    end
    if opts.show_scope then
        main = tostring(entry.scope or "local") .. "\t" .. main
    end
    return main
end

local function emit(rows, nul)
    if nul then
        if #rows > 0 then
            io.write(table.concat(rows, "\0") .. "\0")
        end
    else
        for _, row in ipairs(rows) do
            print(row)
        end
    end
end

local function config_entries(git_dir, opts)
    return ConfigStore.entries(git_dir, {
        scope = opts.scope,
        file = opts.file and shell.resolve(opts.file) or nil,
        includes = opts.includes,
    })
end

local function list_entries(git_dir, opts)
    local rows = {}
    for _, entry in ipairs(config_entries(git_dir, opts)) do
        rows[#rows + 1] = format_entry(entry, opts, false)
    end
    emit(rows, opts.nul)
end

local function get_entries(git_dir, opts)
    local key = opts.values[1]
    if not key then
        error("usage: git config get <name>", 0)
    end
    if opts.url then
        key = key .. "." .. opts.url
    end
    local matches = {}
    for _, entry in ipairs(config_entries(git_dir, opts)) do
        if entry_matches(entry, opts, key) then
            matches[#matches + 1] = entry
        end
    end
    if #matches == 0 then
        if opts.default ~= nil then
            emit({ normalize_value(opts.default, opts.type) }, opts.nul)
            return 0
        end
        return 1
    end
    if not opts.all and not opts.regexp then
        matches = { matches[#matches] }
    end
    local rows = {}
    for _, entry in ipairs(matches) do
        rows[#rows + 1] = format_entry(entry, opts, true)
    end
    emit(rows, opts.nul)
    return 0
end

local function get_colorbool(git_dir, opts)
    local key = opts.values[1]
    local stdout_is_tty = opts.values[2]
    local value = ConfigStore.get(git_dir, key) or ConfigStore.get(git_dir, "color.ui") or "auto"
    value = tostring(value):lower()
    local enabled = value == "always" or value == "true" or value == "yes" or value == "on"
    if value == "auto" then
        enabled = stdout_is_tty == "true" or stdout_is_tty == "1"
    end
    print(enabled and "true" or "false")
end

function Config.run(args, cwd)
    local opts = parse_args(args)
    if opts.command == "edit" then
        error("fatal: config edit is not supported in CraftOS", 0)
    end
    local for_write = opts.command == "set" or opts.command == "unset"
        or opts.command == "rename-section" or opts.command == "remove-section"
    local git_dir, path = resolve_context(cwd, opts, for_write)
    if opts.command == "list" then
        list_entries(git_dir, opts)
    elseif opts.command == "get" then
        return get_entries(git_dir, opts)
    elseif opts.command == "set" then
        if #opts.values < 2 then
            error("usage: git config set <name> <value>", 0)
        end
        ConfigStore.set_path(path, opts.values[1], normalize_value(opts.values[2], opts.type), {
            append = opts.append,
            all = opts.all,
            value_pattern = opts.value_pattern,
            fixed_value = opts.fixed_value,
        })
    elseif opts.command == "unset" then
        if #opts.values < 1 then
            error("usage: git config unset <name>", 0)
        end
        ConfigStore.unset_path(path, opts.values[1], {
            all = opts.all,
            value_pattern = opts.value_pattern,
            fixed_value = opts.fixed_value,
        })
    elseif opts.command == "rename-section" then
        if #opts.values < 2 then
            error("usage: git config rename-section <old-name> <new-name>", 0)
        end
        ConfigStore.rename_section_path(path, opts.values[1], opts.values[2])
    elseif opts.command == "remove-section" then
        if #opts.values < 1 then
            error("usage: git config remove-section <name>", 0)
        end
        ConfigStore.remove_section_path(path, opts.values[1])
    elseif opts.command == "get-colorbool" then
        get_colorbool(git_dir, opts)
    end
    return 0
end

function Config.cli(argv, env)
    return Config.run(argv, env.cwd)
end

return Config
