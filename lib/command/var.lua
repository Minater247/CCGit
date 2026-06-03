local ConfigStore = loadModule("lib.config_store")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local Var = {}

function Var.run(args, cwd)
    local key = args and args[1]
    local _, git_dir = Path.find_repo(cwd or ".")
    local function ident()
        local identity = ConfigStore.require_identity(git_dir)
        return identity.name .. " <" .. identity.email .. "> " .. tostring(Util.unix_time()) .. " +0000"
    end
    local values = {
        GIT_AUTHOR_IDENT = ident,
        GIT_COMMITTER_IDENT = ident,
        GIT_PAGER = "cat",
        GIT_DEFAULT_BRANCH = "main",
        GIT_SHELL_PATH = "/bin/sh",
    }
    if key == "-l" then
        if git_dir then
            for _, line in ipairs(Util.split_lines(ConfigStore.read(git_dir))) do
                if line:match("^%s*[%w%.%-]+%s*=") then
                    print((line:gsub("^%s+", "")))
                end
            end
        end
        local names = { "GIT_COMMITTER_IDENT", "GIT_AUTHOR_IDENT", "GIT_PAGER", "GIT_DEFAULT_BRANCH", "GIT_SHELL_PATH" }
        for _, name in ipairs(names) do
            local value = values[name]
            if type(value) == "function" then
                value = value()
            end
            print(name .. "=" .. value)
        end
        return
    end
    if not key or not values[key] then
        error("usage: git var (-l | <variable>)")
    end
    local value = values[key]
    if type(value) == "function" then
        value = value()
    end
    print(value)
end

function Var.cli(argv, env)
    return Var.run(argv, env.cwd)
end

return Var
