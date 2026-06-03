local Text = {}

function Text.content_lines(content)
    local lines = {}
    content = tostring(content or "")
    local pos = 1
    while pos <= #content do
        local next_nl = content:find("\n", pos, true)
        if next_nl then
            lines[#lines + 1] = content:sub(pos, next_nl - 1)
            pos = next_nl + 1
        else
            lines[#lines + 1] = content:sub(pos)
            break
        end
    end
    if #content == 0 then
        return {}
    end
    return lines
end

return Text
