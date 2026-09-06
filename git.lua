local git_path

do
    local source = debug.getinfo(1, "S").source

    local function dirname(path)
        local dir = path:match("(.*/)")
        if dir then
            dir = dir:gsub("/+$", "")
            if dir == "" then return "/" end
            return dir
        end
        return "."
    end

    if source:sub(1, 1) == "@" then
        git_path = dirname(source:sub(2))
    else
        git_path = dirname(shell.getRunningProgram())
    end

    if git_path ~= "/" and git_path:sub(1, 1) ~= "/" then
        git_path = shell.resolve(git_path)
    end
end

local base_env = _ENV or _G
local _GIT = {
    git_path = git_path,
    version = "0.1.0",
    loaded_modules = {},
}

_G._GIT = _GIT

local repo_aliases = {
    stage = "add",
    fsck_objects = "fsck",
}

setmetatable(_GIT, {
    __index = function(_, key)
        local repo = rawget(_GIT, "Repo")
        if repo then
            local repo_key = repo_aliases[key] or key
            local value = repo[repo_key]
            if value ~= nil then
                return value
            end
        end
        local global = _G[key]
        if global ~= nil then
            return global
        end
        return base_env[key]
    end,
})

local function module_candidates(module)
    local path = git_path .. "/" .. module:gsub("%.", "/")
    return path .. ".lua", path .. "/init.lua"
end

local function load_with_env(path)
    if _VERSION == "Lua 5.1" then
        local chunk, err = loadfile(path)
        if not chunk then
            return nil, err
        end
        setfenv(chunk, _GIT)
        return chunk
    end
    return loadfile(path, "t", _GIT)
end

local function loadModule(module, opts)
    opts = opts or {}

    local cached = _GIT.loaded_modules[module]
    if cached ~= nil then
        if type(cached) == "table" and cached.__ccgit_lazy_proxy and opts.immediate then
            return cached.__ccgit_materialize()
        end
        return cached
    end

    local module_path, init_path = module_candidates(module)
    local chunk, err = load_with_env(module_path)
    if not chunk then
        chunk, err = load_with_env(init_path)
    end
    if not chunk then
        error("failed to load " .. module .. ": " .. tostring(err), 2)
    end

    local resolved = false
    local mod

    local function materialize()
        if not resolved then
            mod = chunk()
            if mod == nil then
                mod = true
            end
            resolved = true
            _GIT.loaded_modules[module] = mod
        end
        return mod
    end

    if opts.immediate then
        return materialize()
    end

    local proxy = {
        __ccgit_lazy_proxy = true,
        __ccgit_materialize = materialize,
    }
    setmetatable(proxy, {
        __index = function(_, key)
            return materialize()[key]
        end,
        __newindex = function(_, key, value)
            materialize()[key] = value
        end,
        __call = function(_, ...)
            return materialize()(...)
        end,
        __len = function()
            return #materialize()
        end,
        __pairs = function()
            return pairs(materialize())
        end,
        __tostring = function()
            return tostring(materialize())
        end,
    })
    _GIT.loaded_modules[module] = proxy
    return proxy
end

_GIT.loadModule = loadModule
_GIT.Sha1 = loadModule("lib.sha1")
_GIT.Zlib = loadModule("lib.zlib")
_GIT.Decode = loadModule("lib.decode")
_GIT.Objects = loadModule("lib.objects")
_GIT.Protocol = loadModule("lib.protocol")
_GIT.Progress = loadModule("lib.progress")
_GIT.Repo = loadModule("lib.repo")
_GIT.CLI = loadModule("lib.cli")
_GIT.FS = loadModule("lib.fs")
_GIT.Util = loadModule("lib.util")
_GIT.Args = loadModule("lib.args")

_GIT.Repo.version = _GIT.version

_GIT.sha1_binary = _GIT.Sha1.binary
_GIT.sha1_hex = _GIT.Sha1.hex
_GIT.zlib_store = _GIT.Zlib.store
_GIT.zlib_inflate = _GIT.Zlib.inflate
_GIT.print_help = _GIT.CLI.print_help

_GIT.pkt_line = _GIT.Protocol.pkt_line
_GIT.pkt_flush = _GIT.Protocol.pkt_flush
_GIT.parse_pack = _GIT.Decode.parse_pack
_GIT.write_loose_object = _GIT.Objects.write_loose
_GIT.read_loose_object = _GIT.Objects.read_loose
_GIT.object_oid = _GIT.Objects.object_oid
_GIT.hex_to_bin = _GIT.Util.hex_to_bin
_GIT.bin_to_hex = _GIT.Util.bin_to_hex
_GIT.checkout_commit = _GIT.Objects.checkout_commit
_GIT.parse_tree = _GIT.Objects.parse_tree
_GIT.init_repo = _GIT.Repo.init_repo
_GIT.progress = _GIT.Progress

local function clean_cli_error(err)
    local message = tostring(err or "")
    message = message:gsub("^.-%.lua:%d+:%s*", "")
    return message
end

local function write_stderr(message)
    message = tostring(message or "")
    if io.stderr then
        io.stderr:write(message .. "\n")
    elseif printError then
        printError(message)
    else
        print(message)
    end
end

function _GIT.main(argv)
    local ok, code_or_err = pcall(function()
        return _GIT.CLI.main(argv, _GIT.version)
    end)
    if ok then
        return code_or_err or 0
    end
    local message = clean_cli_error(code_or_err)
    write_stderr(message)
    if message:match("^usage:") or message:find("\nusage:", 1, true) then
        return 129
    end
    return message:match("^fatal:") and 128 or 1
end

function _GIT.exit(code)
    if code ~= 0 then
        error("", 0)
    end
    return true
end

if rawget(_G, "__GIT_TEST") then
    return
end

local argv = { ... }
return _GIT.exit(_GIT.main(argv))
