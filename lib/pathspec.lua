local Path = loadModule("lib.path")
local Pattern = loadModule("lib.pattern")
local Util = loadModule("lib.util")

local Pathspec = {}

local function has_glob(spec)
    return spec:find("[%*%?%[]") ~= nil
end

function Pathspec.normalize(specs, repo, cwd)
    local out = {}
    for _, spec in ipairs(specs or {}) do
        local trimmed = tostring(spec):gsub("/+$", "")
        if trimmed == "" or trimmed == "." then
            out[#out + 1] = ""
        elseif has_glob(trimmed) then
            out[#out + 1] = trimmed
        else
            out[#out + 1] = Util.normalize_path(Path.relpath(repo, Path.resolve_from(cwd, trimmed)))
        end
    end
    return out
end

function Pathspec.matches_one(spec, path)
    if spec == "" then
        return true
    end
    if path == spec then
        return true
    end
    if path:sub(1, #spec + 1) == spec .. "/" then
        return true
    end
    if has_glob(spec) then
        return path:match(Pattern.glob_to_pattern(spec)) ~= nil
    end
    return false
end

function Pathspec.names(specs, path)
    for _, spec in ipairs(specs or {}) do
        if spec ~= "" then
            if spec == path then
                return true
            end
            if has_glob(spec) and path:match(Pattern.glob_to_pattern(spec)) then
                return true
            end
        end
    end
    return false
end

function Pathspec.has_glob(specs)
    for _, spec in ipairs(specs or {}) do
        if has_glob(spec) then
            return true
        end
    end
    return false
end

function Pathspec.matches(specs, path)
    if not specs or #specs == 0 then
        return true
    end
    for _, spec in ipairs(specs) do
        if Pathspec.matches_one(spec, path) then
            return true
        end
    end
    return false
end

function Pathspec.reaches_into(specs, dir)
    if not specs or #specs == 0 then
        return false
    end
    local prefix = dir .. "/"
    for _, spec in ipairs(specs) do
        if spec == "" then
            return false
        end
        if has_glob(spec) then
            return true
        end
        if spec:sub(1, #prefix) == prefix then
            return true
        end
    end
    return false
end

return Pathspec
