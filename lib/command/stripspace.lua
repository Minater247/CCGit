local Util = loadModule("lib.util")

local Stripspace = {}

local function clean_stripspace(data, strip_comments, comment_lines)
    local lines = Util.split_lines(data:gsub("\r\n", "\n"):gsub("\r", "\n"))
    local out = {}
    local pending_blank = false
    for _, line in ipairs(lines) do
        line = line:gsub("[ \t]+$", "")
        if strip_comments and line:match("^#") then
        elseif comment_lines then
            out[#out + 1] = line == "" and "#" or ("# " .. line)
        elseif line == "" then
            if #out > 0 then
                pending_blank = true
            end
        else
            if pending_blank then
                out[#out + 1] = ""
                pending_blank = false
            end
            out[#out + 1] = line
        end
    end
    if #out == 0 then
        return ""
    end
    return table.concat(out, "\n") .. "\n"
end

function Stripspace.run(args)
    local strip_comments = false
    local comment_lines = false
    for _, arg in ipairs(args or {}) do
        if arg == "-s" or arg == "--strip-comments" then
            strip_comments = true
        elseif arg == "-c" or arg == "--comment-lines" then
            comment_lines = true
        end
    end
    io.write(clean_stripspace(io.read("*a") or "", strip_comments, comment_lines))
end

function Stripspace.cli(argv)
    return Stripspace.run(argv)
end

return Stripspace
