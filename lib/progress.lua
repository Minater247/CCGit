local Progress = {}

local function now_ms()
    return os.epoch("utc")
end

local function terminal_width()
    local w = term.getSize()
    return w
end

local function wrapped_lines(text)
    local w = terminal_width()
    if not w or w <= 0 or #text <= w then
        return { text }
    end
    local out = {}
    local pos = 1
    while pos <= #text do
        out[#out + 1] = text:sub(pos, pos + w - 1)
        pos = pos + w
    end
    return out
end

local function clear_active_block(self)
    if not self.active then
        return
    end
    local start_y = self.active_y or select(2, term.getCursorPos())
    local lines = self.active_lines or 1
    for i = 0, lines - 1 do
        term.setCursorPos(1, start_y + i)
        term.clearLine()
    end
    term.setCursorPos(1, start_y)
end

local function write_wrapped_status(lines)
    for i = 1, #lines do
        if i > 1 then
            local _, y = term.getCursorPos()
            term.setCursorPos(1, y + 1)
            term.clearLine()
        end
        term.write(lines[i])
    end
end

function Progress.yield()
    local id = os.startTimer(0)
    repeat
        local _, timer_id = os.pullEvent("timer")
    until timer_id == id
end

function Progress.maybe(state, step)
    step = step or 1
    local count = (state._yield_count or 0) + step
    if count < 4096 and state._last_yield_ms then
        state._yield_count = count
        return
    end
    state._yield_count = count
    local t = now_ms()
    if count >= 4096 or not state._last_yield_ms or t - state._last_yield_ms >= 50 then
        state._yield_count = 0
        state._last_yield_ms = t
        Progress.yield()
    end
end

function Progress.new(opts)
    opts = opts or {}
    return setmetatable({
        quiet = opts.quiet,
        active = false,
        _last_yield_ms = now_ms(),
    }, { __index = Progress })
end

function Progress:line(text)
    if self.quiet then
        return
    end
    if self.active then
        term.setCursorPos(1, (self.active_y or select(2, term.getCursorPos())) + (self.active_lines or 1))
        self.active = false
        self.active_y = nil
        self.active_lines = nil
    end
    for _, line in ipairs(wrapped_lines(text)) do
        print(line)
    end
    Progress.yield()
end

function Progress:status(text, done)
    if self.quiet then
        return
    end
    local lines = wrapped_lines(text)
    if done then
        if self.active then
            clear_active_block(self)
            self.active = false
            self.active_y = nil
            self.active_lines = nil
            for _, line in ipairs(lines) do
                print(line)
            end
            Progress.yield()
            return
        end
        self:line(text)
        return
    end
    local _, y = term.getCursorPos()
    if not self.active then
        self.active_y = y
    end
    clear_active_block(self)
    write_wrapped_status(lines)
    self.active = true
    self.active_lines = #lines
    self._last_status = text
    Progress.yield()
end

function Progress:remote(chunk)
    if self.quiet then
        return
    end
    chunk = tostring(chunk or "")
    local current = self._remote_partial or ""
    for i = 1, #chunk do
        local ch = chunk:sub(i, i)
        if ch == "\r" then
            current = current:gsub("\n$", "")
            if current ~= "" then
                self:status("remote: " .. current, false)
            end
            current = ""
        elseif ch == "\n" then
            current = current:gsub("\n$", "")
            if current ~= "" then
                self:status("remote: " .. current, true)
            end
            current = ""
        else
            current = current .. ch
        end
    end
    self._remote_partial = current
end

function Progress:receiving(done, total, bytes)
    local percent = total > 0 and math.floor(done * 100 / total) or 100
    local size = bytes and (", " .. string.format("%.2f KiB", bytes / 1024)) or ""
    self:status(string.format("Receiving objects: %d%% (%d/%d)%s", percent, done, total, size), done >= total)
end

function Progress:resolving(done, total)
    if total <= 0 then
        return
    end
    local percent = math.floor(done * 100 / total)
    self:status(string.format("Resolving deltas: %d%% (%d/%d)", percent, done, total), done >= total)
end

return Progress
