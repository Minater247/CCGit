local Args = {}

local function is_value_option(spec, name)
    return spec.options[name] == "value"
end

local function is_optional_option(spec, name)
    return spec.options[name] == "optional"
end

local function set_option(parsed, name, value)
    parsed.options[name] = value
    parsed.occurrences[#parsed.occurrences + 1] = {
        kind = "option",
        name = name,
        value = value,
    }
end

local function set_flag(parsed, name, value)
    value = value == nil and true or value
    parsed.flags[name] = value
    parsed.occurrences[#parsed.occurrences + 1] = {
        kind = "flag",
        name = name,
        value = value,
    }
end

function Args.parse(argv, spec)
    local parsed = {
        raw = argv,
        flags = {},
        options = {},
        occurrences = {},
        values = {},
        passthrough = {},
    }
    local passthrough = false
    local i = 1
    while i <= #argv do
        local arg = argv[i]
        if passthrough then
            parsed.passthrough[#parsed.passthrough + 1] = arg
        elseif arg == "--" then
            passthrough = true
        elseif type(arg) == "string" and arg:sub(1, 2) == "--" and #arg > 2 then
            local body = arg:sub(3)
            local eq = body:find("=", 1, true)
            if eq then
                local name = body:sub(1, eq - 1)
                set_option(parsed, name, body:sub(eq + 1))
            elseif body:sub(1, 3) == "no-" then
                set_flag(parsed, body:sub(4), false)
            elseif is_value_option(spec, body) then
                i = i + 1
                if i > #argv then
                    error("option '--" .. body .. "' requires a value")
                end
                set_option(parsed, body, argv[i])
            elseif is_optional_option(spec, body) then
                set_flag(parsed, body)
            else
                set_flag(parsed, body)
            end
        elseif type(arg) == "string" and arg:sub(1, 1) == "-" and arg ~= "-" then
            local cluster = arg:sub(2)
            local consumed_value = false
            for n = 1, #cluster do
                local name = cluster:sub(n, n)
                if is_value_option(spec, name) then
                    local rest = cluster:sub(n + 1)
                    if rest ~= "" then
                        set_option(parsed, name, rest)
                    else
                        i = i + 1
                        if i > #argv then
                            error("option '-" .. name .. "' requires a value")
                        end
                        set_option(parsed, name, argv[i])
                    end
                    consumed_value = true
                    break
                elseif is_optional_option(spec, name) then
                    local rest = cluster:sub(n + 1)
                    if rest ~= "" then
                        set_option(parsed, name, rest)
                    else
                        set_flag(parsed, name)
                    end
                    consumed_value = true
                    break
                else
                    set_flag(parsed, name)
                end
            end
            if not consumed_value and cluster == "" then
                parsed.values[#parsed.values + 1] = arg
            end
        else
            parsed.values[#parsed.values + 1] = arg
        end
        i = i + 1
    end
    return parsed
end

return Args
