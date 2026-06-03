local Util = loadModule("lib.util")

local InterpretTrailers = {}

local function parse_trailer_arg(text)
    local key, value = tostring(text or ""):match("^([^:]+):%s*(.*)$")
    if not key then
        key, value = tostring(text or ""):match("^([^=]+)=(.*)$")
    end
    if not key then
        error("invalid trailer: " .. tostring(text))
    end
    return key:gsub("^%s+", ""):gsub("%s+$", ""), value:gsub("^%s+", ""):gsub("%s+$", "")
end

function InterpretTrailers.run(args)
    local trailers = {}
    local if_exists = "addIfDifferentNeighbor"
    local only_trailers = false
    local i = 1
    while i <= #(args or {}) do
        local arg = args[i]
        if arg == "--trailer" then
            local key, value = parse_trailer_arg(args[i + 1])
            trailers[#trailers + 1] = { key = key, value = value }
            i = i + 1
        elseif arg:match("^%-%-trailer=") then
            local key, value = parse_trailer_arg(arg:match("=(.+)$"))
            trailers[#trailers + 1] = { key = key, value = value }
        elseif arg == "--if-exists" then
            if_exists = args[i + 1] or if_exists
            i = i + 1
        elseif arg:match("^%-%-if%-exists=") then
            if_exists = arg:match("=(.+)$")
        elseif arg == "--only-trailers" then
            only_trailers = true
        elseif arg == "--parse" then
            only_trailers = true
        elseif arg:sub(1, 1) == "-" then
            error("unsupported interpret-trailers option: " .. arg)
        end
        i = i + 1
    end
    local input = io.read("*a") or ""
    local lines = Util.split_lines(input:gsub("\n$", ""))
    local body_end = #lines
    while body_end > 0 and lines[body_end] == "" do
        body_end = body_end - 1
    end
    local trailer_start = body_end + 1
    while trailer_start > 1 and lines[trailer_start - 1]:match("^[%w][%w%-]*:%s*") do
        trailer_start = trailer_start - 1
    end
    local body = {}
    local existing = {}
    local had_existing_trailers = false
    for n = 1, body_end do
        if n < trailer_start then
            body[#body + 1] = lines[n]
        else
            existing[#existing + 1] = lines[n]
            had_existing_trailers = true
        end
    end
    while #body > 0 and body[#body] == "" do
        table.remove(body)
    end
    for _, trailer in ipairs(trailers) do
        local line = trailer.key .. ": " .. trailer.value
        local replaced = false
        if if_exists == "replace" then
            for n = 1, #existing do
                if existing[n]:lower():match("^" .. trailer.key:lower():gsub("%-", "%%-") .. ":%s*") then
                    existing[n] = line
                    replaced = true
                    break
                end
            end
        end
        if not replaced then
            existing[#existing + 1] = line
        end
    end
    local out = {}
    if not only_trailers then
        for _, line in ipairs(body) do out[#out + 1] = line end
        if #existing > 0 and #out > 0 and out[#out] ~= "" and not had_existing_trailers then
            out[#out + 1] = ""
        end
    end
    for _, line in ipairs(existing) do out[#out + 1] = line end
    if #out > 0 then
        io.write(table.concat(out, "\n") .. "\n")
    end
end

function InterpretTrailers.cli(argv)
    return InterpretTrailers.run(argv)
end

return InterpretTrailers
