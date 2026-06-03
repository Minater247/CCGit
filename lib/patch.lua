local Progress = loadModule("lib.progress")
local Text = loadModule("lib.text")

local Patch = {}

function Patch.parse_apply(data)
    local lines = Text.content_lines(data)
    local patches = {}
    local current
    local current_hunk
    for _, line in ipairs(lines) do
        local a, b = line:match("^diff %-%-git a/(.-) b/(.+)$")
        if a then
            current = { old_path = a, new_path = b, hunks = {}, new_file = false, deleted_file = false }
            patches[#patches + 1] = current
            current_hunk = nil
        elseif current and line:match("^new file mode ") then
            current.new_file = true
        elseif current and line:match("^deleted file mode ") then
            current.deleted_file = true
        elseif current and line:match("^%-%-%- ") then
            local path = line:match("^%-%-%- a/(.+)$")
            current.old_path = path or current.old_path
            if line:match("^%-%-%- /dev/null") then
                current.new_file = true
            end
        elseif current and line:match("^%+%+%+ ") then
            local path = line:match("^%+%+%+ b/(.+)$")
            current.new_path = path or current.new_path
            if line:match("^%+%+%+ /dev/null") then
                current.deleted_file = true
            end
        elseif current and line:match("^@@ ") then
            local old_start, old_count, new_start, new_count = line:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")
            if not old_start then
                error("invalid patch hunk header: " .. line)
            end
            current_hunk = {
                old_start = tonumber(old_start),
                old_count = old_count ~= "" and tonumber(old_count) or 1,
                new_start = tonumber(new_start),
                new_count = new_count ~= "" and tonumber(new_count) or 1,
                lines = {},
            }
            current.hunks[#current.hunks + 1] = current_hunk
        elseif current_hunk and (line:sub(1, 1) == " " or line:sub(1, 1) == "+" or line:sub(1, 1) == "-") then
            current_hunk.lines[#current_hunk.lines + 1] = { op = line:sub(1, 1), text = line:sub(2) }
        elseif line:match("^\\ No newline at end of file") then
        end
    end
    if #patches == 0 then
        error("No valid patches in input")
    end
    return patches
end

function Patch.apply_hunks(content, patch, reverse, progress)
    local source = Text.content_lines(content)
    local out = {}
    local src_pos = 1
    for _, hunk in ipairs(patch.hunks) do
        local start = (reverse and hunk.new_start or hunk.old_start)
        while src_pos < start do
            out[#out + 1] = source[src_pos]
            src_pos = src_pos + 1
        end
        for _, row in ipairs(hunk.lines) do
            local op = row.op
            if reverse then
                if op == "+" then op = "-" elseif op == "-" then op = "+" end
            end
            if op == " " then
                if source[src_pos] ~= row.text then
                    error("patch does not apply")
                end
                out[#out + 1] = source[src_pos]
                src_pos = src_pos + 1
            elseif op == "-" then
                if source[src_pos] ~= row.text then
                    error("patch does not apply")
                end
                src_pos = src_pos + 1
            elseif op == "+" then
                out[#out + 1] = row.text
            end
        end
        Progress.maybe(progress or Patch)
    end
    while src_pos <= #source do
        out[#out + 1] = source[src_pos]
        src_pos = src_pos + 1
    end
    if #out == 0 then
        return ""
    end
    return table.concat(out, "\n") .. "\n"
end

return Patch
