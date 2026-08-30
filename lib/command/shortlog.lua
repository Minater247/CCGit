local Mailmap = loadModule("lib.mailmap")
local Path = loadModule("lib.path")
local Pathspec = loadModule("lib.pathspec")
local Pretty = loadModule("lib.pretty")
local Refs = loadModule("lib.refs")
local Revwalk = loadModule("lib.revwalk")
local Util = loadModule("lib.util")

local Shortlog = {}

local function wrap(text, width, indent1, indent2)
    if width <= 0 then
        return { string.rep(" ", indent1) .. text }
    end
    local out = {}
    local line
    local indent = indent1
    for word in text:gmatch("%S+") do
        if not line then
            line = string.rep(" ", indent) .. word
        elseif #line + 1 + #word <= width then
            line = line .. " " .. word
        else
            out[#out + 1] = line
            indent = indent2
            line = string.rep(" ", indent) .. word
        end
    end
    out[#out + 1] = line or string.rep(" ", indent1)
    return out
end

local function ident_text(ident, email)
    if email and ident.email ~= "" then
        return ident.name .. " <" .. ident.email .. ">"
    end
    return ident.name
end

local function mapped_ident(map, ident)
    local name, email = Mailmap.lookup(map, ident.name, ident.email)
    return { name = name, email = email }
end

local function expand(format, commit, map)
    return Pretty.expand(format, commit, map)
end

local function trailer_values(commit, token)
    local out = {}
    for _, line in ipairs(Util.split_lines(commit.message)) do
        local key, value = line:match("^([%w%-]+):%s*(.*)$")
        if key and key:lower() == token:lower() then
            out[#out + 1] = value
        end
    end
    return out
end

local function parse_group(spec)
    if spec == "author" or spec == "committer" then
        return { kind = spec }
    end
    local trailer = spec:match("^trailer:(.+)$")
    if trailer then
        return { kind = "trailer", token = trailer }
    end
    local format = spec:match("^format:(.+)$")
    if format then
        return { kind = "format", format = format }
    end
    error("fatal: unknown group type: " .. spec, 0)
end

local function group_keys(group, commit, opts, map)
    if group.kind == "author" or group.kind == "committer" then
        local ident = group.kind == "author" and commit.author_ident or commit.committer_ident
        return { ident_text(mapped_ident(map, ident), opts.email) }
    end
    if group.kind == "trailer" then
        local out = {}
        for _, value in ipairs(trailer_values(commit, group.token)) do
            out[#out + 1] = ident_text(mapped_ident(map, Revwalk.ident(value)), opts.email)
        end
        return out
    end
    return { expand(group.format, commit, map) }
end

local function parse_args(args, git_dir, repo, cwd)
    local opts = {
        summary = false,
        numbered = false,
        email = false,
        width = 0,
        indent1 = 6,
        indent2 = 9,
        format = "%s",
        groups = {},
    }
    local spec = {}
    local include = {}
    local exclude = {}
    local paths = {}
    local i = 1
    local dashdash = false
    local expanded = {}
    for _, arg in ipairs(args) do
        if not dashdash and arg:match("^%-[snec]+$") and #arg > 2 then
            for j = 2, #arg do
                expanded[#expanded + 1] = "-" .. arg:sub(j, j)
            end
        else
            if arg == "--" then
                dashdash = true
            end
            expanded[#expanded + 1] = arg
        end
    end
    args = expanded
    dashdash = false
    while i <= #args do
        local arg = args[i]
        if dashdash then
            paths[#paths + 1] = arg
        elseif arg == "--" then
            dashdash = true
        elseif arg == "-s" or arg == "--summary" then
            opts.summary = true
        elseif arg == "-n" or arg == "--numbered" then
            opts.numbered = true
        elseif arg == "-e" or arg == "--email" then
            opts.email = true
        elseif arg == "-c" or arg == "--committer" then
            opts.groups[#opts.groups + 1] = { kind = "committer" }
        elseif arg == "--group" then
            opts.groups[#opts.groups + 1] = parse_group(args[i + 1] or "")
            i = i + 1
        elseif arg:match("^%-%-group=") then
            opts.groups[#opts.groups + 1] = parse_group(arg:match("=(.+)$"))
        elseif arg == "--format" or arg == "--pretty" then
            opts.format = args[i + 1] or "%s"
            i = i + 1
        elseif arg:match("^%-%-format=") or arg:match("^%-%-pretty=") then
            opts.format = arg:match("=(.*)$")
        elseif arg:match("^%-w") then
            local values = arg:sub(3)
            local width, indent1, indent2 = values:match("^(%d*),?(%d*),?(%d*)$")
            opts.width = tonumber(width) or 76
            opts.indent1 = tonumber(indent1) or 6
            opts.indent2 = tonumber(indent2) or 9
        elseif arg:sub(1, 1) == "-" and arg ~= "-" then
            local used = Revwalk.option(spec, git_dir, arg, args[i + 1], include, exclude)
            if used == nil then
                error("error: unknown switch `" .. arg .. "'\n" ..
                    "usage: git shortlog [<options>] [<revision-range>] [[--] <path>...]", 0)
            end
            i = i + used
        else
            if spec.negate then
                Revwalk.add_rev(git_dir, arg, exclude, include)
            else
                Revwalk.add_rev(git_dir, arg, include, exclude)
            end
        end
        i = i + 1
    end
    if #opts.groups == 0 then
        opts.groups[1] = { kind = "author" }
    end
    spec.include = include
    spec.exclude = exclude
    spec.reverse = true
    spec.paths = Pathspec.normalize(paths, repo, cwd)
    return opts, spec
end

function Shortlog.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts, spec = parse_args(args, git_dir, repo, cwd)
    if #spec.include == 0 then
        local head = Refs.head_oid(git_dir)
        if not head or head == "" then
            return 0
        end
        spec.include = { head }
    end
    local map = Mailmap.load(repo, git_dir)
    local groups = {}
    local order = {}
    for _, commit in ipairs(Revwalk.walk(git_dir, spec)) do
        local keys = {}
        for _, group in ipairs(opts.groups) do
            for _, key in ipairs(group_keys(group, commit, opts, map)) do
                keys[#keys + 1] = key
            end
        end
        for _, key in ipairs(keys) do
            if not groups[key] then
                groups[key] = {}
                order[#order + 1] = key
            end
            local entries = groups[key]
            entries[#entries + 1] = expand(opts.format, commit, map)
        end
    end
    table.sort(order, function(a, b)
        if opts.numbered and #groups[a] ~= #groups[b] then
            return #groups[a] > #groups[b]
        end
        return a < b
    end)
    for _, key in ipairs(order) do
        local entries = groups[key]
        if opts.summary then
            print(string.format("%6d\t%s", #entries, key))
        else
            print(key .. " (" .. tostring(#entries) .. "):")
            for _, entry in ipairs(entries) do
                for _, line in ipairs(wrap(entry, opts.width, opts.indent1, opts.indent2)) do
                    print(line)
                end
            end
            print("")
        end
    end
    return 0
end

function Shortlog.cli(argv, env)
    return Shortlog.run(argv, env.cwd)
end

return Shortlog
