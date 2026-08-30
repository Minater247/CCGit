local CheckRefFormat = {}

local function normalize_ref(ref)
    ref = ref:gsub("^/+", "")
    ref = ref:gsub("/+", "/")
    return ref
end

local function valid_ref(ref, opts)
    if not ref or ref == "" then
        return false
    end
    local pattern_count = select(2, ref:gsub("%*", ""))
    if pattern_count > 0 and (not opts.refspec_pattern or pattern_count > 1) then
        return false
    end
    local check = ref:gsub("%*", "x")
    if not opts.allow_onelevel and not check:find("/", 1, true) then
        return false
    end
    if check:find("..", 1, true)
        or check:find("//", 1, true)
        or check:match("^/")
        or check:match("/$")
        or check:match("%.lock$")
        or check:match("[ ~^:?%[\\]")
        or check:match("@{")
        or check:match("^@$")
    then
        return false
    end
    for part in check:gmatch("[^/]+") do
        if part == "." or part:match("^%.") or part:match("%.$") then
            return false
        end
    end
    return true
end

function CheckRefFormat.run(args)
    local opts = { allow_onelevel = false, normalize = false, branch = false, refspec_pattern = false }
    local values = {}
    for _, arg in ipairs(args) do
        if arg == "--allow-onelevel" then
            opts.allow_onelevel = true
        elseif arg == "--normalize" then
            opts.normalize = true
        elseif arg == "--branch" then
            opts.branch = true
            opts.allow_onelevel = true
        elseif arg == "--refspec-pattern" then
            opts.refspec_pattern = true
        elseif arg:sub(1, 1) ~= "-" or opts.branch then
            values[#values + 1] = arg
        end
    end
    local ref = values[#values]
    if not ref then
        error("usage: git check-ref-format <refname>")
    end
    if opts.normalize then
        ref = normalize_ref(ref)
    end
    if not valid_ref(ref, opts) then
        if opts.branch then
            error("fatal: '" .. ref .. "' is not a valid branch name", 0)
        end
        error("invalid ref format: " .. ref)
    end
    if opts.normalize or opts.branch then
        print(ref)
    end
end

function CheckRefFormat.cli(argv)
    return CheckRefFormat.run(argv)
end

return CheckRefFormat
