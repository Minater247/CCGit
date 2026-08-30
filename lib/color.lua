local ConfigStore = loadModule("lib.config_store")

local Color = {}

local palette = {
    branch_current = "green",
    branch_remote = "red",
    commit = "yellow",
    diff_added = "green",
    diff_hunk = "cyan",
    diff_meta = "white",
    diff_removed = "red",
    error = "red",
    grep_filename = "magenta",
    grep_match = "red",
    help = "white",
    staged = "green",
    unstaged = "red",
    untracked = "red",
}

local function normalize_when(value)
    if value == nil then
        return nil
    end
    local lower = tostring(value):lower()
    if lower == "always" then
        return "always"
    end
    if lower == "auto" or lower == "true" or lower == "yes" or lower == "on" or lower == "1" then
        return "auto"
    end
    if lower == "never" or lower == "false" or lower == "no" or lower == "off" or lower == "0" then
        return "never"
    end
    return "auto"
end

local function color_value(name)
    return colors[palette[name] or name] or colors.white
end

local function expand_tabs(text)
    text = tostring(text or "")
    if not text:find("\t", 1, true) then
        return text
    end
    local col = term.getCursorPos()
    local out = {}
    for i = 1, #text do
        local ch = text:sub(i, i)
        if ch == "\t" then
            local spaces = 8 - ((col - 1) % 8)
            out[#out + 1] = string.rep(" ", spaces)
            col = col + spaces
        else
            out[#out + 1] = ch
            if ch == "\n" or ch == "\r" then
                col = 1
            else
                col = col + 1
            end
        end
    end
    return table.concat(out)
end

function Color.when(git_dir, slot, explicit)
    local when = normalize_when(explicit)
    if when then
        return when
    end
    if slot then
        when = normalize_when(ConfigStore.get(git_dir, "color." .. slot))
        if when then
            return when
        end
    end
    return normalize_when(ConfigStore.get(git_dir, "color.ui")) or "auto"
end

function Color.enabled(git_dir, slot, explicit)
    local when = Color.when(git_dir, slot, explicit)
    if when == "never" then
        return false
    end
    if when == "always" then
        return true
    end
    return term.isColor()
end

function Color.print(enabled, name, text)
    text = expand_tabs(text)
    if not enabled then
        print(text)
        return
    end
    local previous = term.getTextColor()
    term.setTextColor(color_value(name))
    local ok, err = pcall(print, text)
    term.setTextColor(previous)
    if not ok then
        error(err, 0)
    end
end

function Color.write(enabled, name, text)
    text = expand_tabs(text)
    if not enabled then
        io.write(text)
        return
    end
    local previous = term.getTextColor()
    term.setTextColor(color_value(name))
    local ok, err = pcall(io.write, text)
    term.setTextColor(previous)
    if not ok then
        error(err, 0)
    end
end

return Color
