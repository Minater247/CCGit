local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")
local Pattern = loadModule("lib.pattern")
local Util = loadModule("lib.util")

local CheckAttr = {}

local function set_attr_value(out, order, key, value)
    if out[key] == nil then
        order[#order + 1] = key
    end
    out[key] = value
end

local function parse_attr_token(token, out, order)
    if token:sub(1, 1) == "-" then
        set_attr_value(out, order, token:sub(2), "unset")
    elseif token:sub(1, 1) == "!" then
        set_attr_value(out, order, token:sub(2), "unspecified")
    else
        local key, value = token:match("^([^=]+)=(.*)$")
        if key then
            set_attr_value(out, order, key, value)
        else
            set_attr_value(out, order, token, "set")
        end
    end
end

local function attr_values(repo, path)
    local values = {}
    local order = {}
    local attr_path = FS.path_join(repo, ".gitattributes")
    if not FS.exists(attr_path) then
        return values, order
    end
    for _, line in ipairs(Util.split_lines(FS.read_file(attr_path))) do
        line = line:gsub("[ \t]+$", "")
        if line ~= "" and not line:match("^#") then
            local patt, rest = line:match("^(%S+)%s+(.+)$")
            if patt and Pattern.matches_path(patt, path) then
                for token in rest:gmatch("%S+") do
                    parse_attr_token(token, values, order)
                end
            end
        end
    end
    return values, order
end

function CheckAttr.run(args, cwd)
    local repo = Path.require_repo(cwd or ".")
    local all = false
    local stdin = false
    local attrs = {}
    local paths = {}
    local path_mode = false
    local saw_double_dash = false
    for _, arg in ipairs(args or {}) do
        if path_mode then
            paths[#paths + 1] = arg
        elseif arg == "--" then
            path_mode = true
            saw_double_dash = true
        elseif arg == "-a" or arg == "--all" then
            all = true
        elseif arg == "--stdin" then
            stdin = true
        elseif arg == "-z" or arg == "--cached" then
        elseif arg:sub(1, 1) ~= "-" then
            attrs[#attrs + 1] = arg
        end
    end
    if not saw_double_dash and not stdin and not all and #attrs > 1 then
        local first = attrs[1]
        paths = {}
        for i = 2, #attrs do
            paths[#paths + 1] = attrs[i]
        end
        attrs = { first }
    end
    if stdin then
        local data = io.read("*a") or ""
        for path in data:gmatch("([^\n]+)") do
            paths[#paths + 1] = path:gsub("\r$", "")
        end
    end
    if not all and #attrs == 0 then
        error("usage: git check-attr [-a|--all|<attr>...] -- <pathname>...")
    end
    for _, path in ipairs(paths) do
        local values, order = attr_values(repo, Util.normalize_path(path))
        if all then
            for _, name in ipairs(order) do
                print(path .. ": " .. name .. ": " .. values[name])
            end
        else
            for _, name in ipairs(attrs) do
                print(path .. ": " .. name .. ": " .. (values[name] or "unspecified"))
            end
        end
    end
end

function CheckAttr.cli(argv, env)
    CheckAttr.run(argv, env.cwd)
end

return CheckAttr
