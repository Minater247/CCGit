local Pattern = {}

function Pattern.glob_to_pattern(glob)
    local magic = "().%+-*?[^$"
    local out = {}
    for i = 1, #glob do
        local c = glob:sub(i, i)
        if c == "*" then
            out[#out + 1] = ".*"
        elseif c == "?" then
            out[#out + 1] = "."
        elseif magic:find(c, 1, true) then
            out[#out + 1] = "%" .. c
        else
            out[#out + 1] = c
        end
    end
    return "^" .. table.concat(out) .. "$"
end

function Pattern.matches_path(pattern, path)
    pattern = pattern:gsub("^/", "")
    local dir_only = pattern:sub(-1) == "/"
    if dir_only then
        pattern = pattern:sub(1, -2)
    end
    if pattern == "" then
        return false
    end
    if pattern:find("/", 1, true) then
        return path:match(Pattern.glob_to_pattern(pattern)) ~= nil
    end
    for part in (path .. "/"):gmatch("([^/]+)/") do
        if part:match(Pattern.glob_to_pattern(pattern)) then
            return true
        end
    end
    return path:match(Pattern.glob_to_pattern(pattern)) ~= nil
end

return Pattern
