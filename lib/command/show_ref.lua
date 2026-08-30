local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")

local ShowRef = {}

local function parse(args)
    local opts = { patterns = {}, heads = false, tags = false, hash = false, abbrev = nil, verify = false, exists = false, quiet = false, head = false }
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "--heads" or arg == "--branches" then
            opts.heads = true
        elseif arg == "--tags" then
            opts.tags = true
        elseif arg == "-s" or arg == "--hash" then
            opts.hash = true
        elseif arg:match("^%-%-hash=") then
            opts.hash = true
            opts.abbrev = tonumber(arg:match("=(%d+)$"))
        elseif arg == "--abbrev" then
            opts.abbrev = 7
        elseif arg:match("^%-%-abbrev=") then
            opts.abbrev = tonumber(arg:match("=(%d+)$")) or 7
        elseif arg == "--verify" then
            opts.verify = true
        elseif arg == "--exists" then
            opts.exists = true
        elseif arg == "-q" or arg == "--quiet" then
            opts.quiet = true
        elseif arg == "--head" then
            opts.head = true
        elseif arg == "--" then
        elseif arg:sub(1, 1) ~= "-" then
            opts.patterns[#opts.patterns + 1] = arg
        end
        i = i + 1
    end
    return opts
end

local function pattern_matches(ref, patterns)
    if #patterns == 0 then
        return true
    end
    for _, pattern in ipairs(patterns) do
        if ref == pattern or ref:sub(-#pattern) == pattern then
            return true
        end
    end
    return false
end

local function print_ref(ref, opts)
    local oid = opts.abbrev and ref.oid:sub(1, opts.abbrev) or ref.oid
    if opts.hash then
        print(oid)
    else
        print(oid .. " " .. ref.name)
    end
end

function ShowRef.run(args, cwd)
    if type(args) == "string" and cwd == nil then
        cwd = args
        args = {}
    end
    local opts = parse(args or {})
    local _, git_dir = Path.require_repo(cwd)
    if opts.exists then
        local ref = opts.patterns[1]
        if ref and Refs.read(git_dir, ref) then
            return nil, 0
        end
        if not opts.quiet then
            if io and io.stderr and io.stderr.write then
                io.stderr:write("error: reference does not exist\n")
            end
        end
        return nil, 2
    end
    local refs = Refs.collect(git_dir)
    if opts.head then
        local head = Refs.head_oid(git_dir)
        if head and head ~= "" then
            refs[#refs + 1] = { name = "HEAD", oid = head }
            table.sort(refs, function(a, b) return a.name < b.name end)
        end
    end
    local matched = false
    for _, ref in ipairs(refs) do
        local is_head = ref.name:match("^refs/heads/") ~= nil
        local is_tag = ref.name:match("^refs/tags/") ~= nil
        local type_ok = (not opts.heads and not opts.tags) or (opts.heads and is_head) or (opts.tags and is_tag)
        local pattern_ok = opts.verify and (#opts.patterns == 0 or ref.name == opts.patterns[1]) or pattern_matches(ref.name, opts.patterns)
        if type_ok and pattern_ok then
            matched = true
            if not opts.quiet then
                print_ref(ref, opts)
            end
        end
    end
    if opts.verify and not matched then
        local ref = opts.patterns[1] or ""
        error("fatal: '" .. ref .. "' - not a valid ref", 0)
    end
    if not matched then
        return nil, 1
    end
    return nil, 0
end

function ShowRef.cli(argv, env)
    local _, code = ShowRef.run(argv, env.cwd)
    return code
end

return ShowRef
