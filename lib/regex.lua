local Regex = {}

local huge = math.huge

local ctype = {}

ctype.alpha = function(b)
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
end
ctype.digit = function(b)
    return b >= 48 and b <= 57
end
ctype.alnum = function(b)
    return ctype.alpha(b) or ctype.digit(b)
end
ctype.upper = function(b)
    return b >= 65 and b <= 90
end
ctype.lower = function(b)
    return b >= 97 and b <= 122
end
ctype.space = function(b)
    return b == 32 or (b >= 9 and b <= 13)
end
ctype.blank = function(b)
    return b == 32 or b == 9
end
ctype.cntrl = function(b)
    return b < 32 or b == 127
end
ctype["print"] = function(b)
    return b >= 32 and b < 127
end
ctype.graph = function(b)
    return b > 32 and b < 127
end
ctype.punct = function(b)
    return ctype.graph(b) and not ctype.alnum(b)
end
ctype.xdigit = function(b)
    return ctype.digit(b) or (b >= 65 and b <= 70) or (b >= 97 and b <= 102)
end
ctype.word = function(b)
    return ctype.alnum(b) or b == 95
end

local function lower_byte(b)
    if b >= 65 and b <= 90 then
        return b + 32
    end
    return b
end

local function upper_byte(b)
    if b >= 97 and b <= 122 then
        return b - 32
    end
    return b
end

local function is_word_at(s, pos)
    if pos < 1 or pos > #s then
        return false
    end
    return ctype.word(s:byte(pos))
end

local escape_sets = {
    w = { fn = ctype.word },
    W = { fn = ctype.word, neg = true },
    s = { fn = ctype.space },
    S = { fn = ctype.space, neg = true },
}

local Parser = {}
Parser.__index = Parser

local function new_parser(pattern, mode)
    return setmetatable({ p = pattern, i = 1, mode = mode, groups = 0, depth = 0 }, Parser)
end

function Parser:eof()
    return self.i > #self.p
end

function Parser:look(n)
    return self.p:sub(self.i, self.i + n - 1)
end

function Parser:fail(message)
    error({ regex = message }, 0)
end

function Parser:at_alt()
    if self.mode == "ere" then
        return self:look(1) == "|"
    end
    return self:look(2) == "\\|"
end

function Parser:at_close()
    if self.depth == 0 then
        return false
    end
    if self.mode == "ere" then
        return self:look(1) == ")"
    end
    return self:look(2) == "\\)"
end

function Parser:parse_alt()
    local branches = { self:parse_branch() }
    while self:at_alt() do
        self.i = self.i + (self.mode == "ere" and 1 or 2)
        branches[#branches + 1] = self:parse_branch()
    end
    return branches
end

function Parser:parse_branch()
    local seq = {}
    while not self:eof() and not self:at_alt() and not self:at_close() do
        local node = self:parse_atom(#seq == 0)
        seq[#seq + 1] = self:parse_quantifiers(node)
    end
    return seq
end

function Parser:parse_interval(prefix)
    local rest = self.p:sub(self.i + prefix)
    local body
    local closing
    if self.mode == "ere" then
        body = rest:match("^([%d,]*)}")
        closing = 1
    else
        body = rest:match("^([%d,]*)\\}")
        closing = 2
    end
    if not body or body == "" then
        return nil
    end
    local min, max
    local low, high = body:match("^(%d*),(%d*)$")
    if low then
        if low == "" then
            return nil
        end
        min = tonumber(low)
        max = high ~= "" and tonumber(high) or huge
    elseif body:match("^%d+$") then
        min = tonumber(body)
        max = min
    else
        return nil
    end
    if max < min then
        self:fail("Invalid content of \\{\\}")
    end
    self.i = self.i + prefix + #body + closing
    return min, max
end

function Parser:parse_quantifiers(node)
    while true do
        local min, max
        if self.mode == "ere" then
            local c = self:look(1)
            if c == "*" then
                min, max = 0, huge
                self.i = self.i + 1
            elseif c == "+" then
                min, max = 1, huge
                self.i = self.i + 1
            elseif c == "?" then
                min, max = 0, 1
                self.i = self.i + 1
            elseif c == "{" then
                min, max = self:parse_interval(1)
            end
        else
            if self:look(1) == "*" then
                min, max = 0, huge
                self.i = self.i + 1
            elseif self:look(2) == "\\{" then
                min, max = self:parse_interval(2)
            elseif self:look(2) == "\\+" then
                min, max = 1, huge
                self.i = self.i + 2
            elseif self:look(2) == "\\?" then
                min, max = 0, 1
                self.i = self.i + 2
            end
        end
        if not min then
            return node
        end
        node = { t = "rep", node = node, min = min, max = max }
    end
end

function Parser:parse_bracket()
    self.i = self.i + 1
    local neg = false
    if self:look(1) == "^" then
        neg = true
        self.i = self.i + 1
    end
    local items = {}
    local first = true
    while true do
        if self:eof() then
            self:fail("Unmatched [, [^, [:, [., or [=")
        end
        local c = self:look(1)
        if c == "]" and not first then
            self.i = self.i + 1
            break
        end
        first = false
        local pair = self:look(2)
        if pair == "[:" then
            local name, rest = self.p:match("^%[:(%a+):%]()", self.i)
            if not name then
                self:fail("Unmatched [, [^, [:, [., or [=")
            end
            local fn = ctype[name]
            if not fn then
                self:fail("Invalid character class name")
            end
            items[#items + 1] = { kind = "class", fn = fn }
            self.i = rest
        elseif pair == "[." or pair == "[=" then
            local mark = pair:sub(2, 2)
            local body, rest = self.p:match("^%[%" .. mark .. "(.-)%" .. mark .. "%]()", self.i)
            if not body then
                self:fail("Unmatched [, [^, [:, [., or [=")
            end
            for k = 1, #body do
                items[#items + 1] = { kind = "char", b = body:byte(k) }
            end
            self.i = rest
        else
            self.i = self.i + 1
            local dash = self:look(1)
            local after = self.p:sub(self.i + 1, self.i + 1)
            if dash == "-" and after ~= "" and after ~= "]" then
                items[#items + 1] = { kind = "range", lo = c:byte(), hi = after:byte() }
                self.i = self.i + 2
            else
                items[#items + 1] = { kind = "char", b = c:byte() }
            end
        end
    end
    return { t = "set", neg = neg, items = items }
end

function Parser:parse_group(prefix)
    self.i = self.i + prefix
    self.groups = self.groups + 1
    local index = self.groups
    self.depth = self.depth + 1
    local alt = self:parse_alt()
    self.depth = self.depth - 1
    if self.mode == "ere" then
        if self:look(1) ~= ")" then
            self:fail("Unmatched ( or \\(")
        end
        self.i = self.i + 1
    else
        if self:look(2) ~= "\\)" then
            self:fail("Unmatched ( or \\(")
        end
        self.i = self.i + 2
    end
    return { t = "group", n = index, alt = alt }
end

function Parser:parse_escape()
    local c = self.p:sub(self.i + 1, self.i + 1)
    if c == "" then
        self:fail("Trailing backslash")
    end
    self.i = self.i + 2
    if c:match("^[1-9]$") then
        return { t = "backref", n = tonumber(c) }
    end
    if c == "b" then
        return { t = "wordb" }
    end
    if c == "B" then
        return { t = "nwordb" }
    end
    if c == "<" then
        return { t = "wstart" }
    end
    if c == ">" then
        return { t = "wend" }
    end
    if c == "`" then
        return { t = "bol" }
    end
    if c == "'" then
        return { t = "eol" }
    end
    local set = escape_sets[c]
    if set then
        return { t = "set", neg = set.neg, items = { { kind = "class", fn = set.fn } } }
    end
    return { t = "char", c = c }
end

function Parser:parse_atom(first)
    local c = self:look(1)
    if self.mode == "ere" then
        if c == "^" then
            self.i = self.i + 1
            return { t = "bol" }
        end
        if c == "$" then
            self.i = self.i + 1
            return { t = "eol" }
        end
        if c == "(" then
            return self:parse_group(1)
        end
        if c == ")" then
            self.i = self.i + 1
            return { t = "char", c = ")" }
        end
        if c == "." then
            self.i = self.i + 1
            return { t = "any" }
        end
        if c == "[" then
            return self:parse_bracket()
        end
        if c == "\\" then
            return self:parse_escape()
        end
        self.i = self.i + 1
        return { t = "char", c = c }
    end
    if c == "^" then
        self.i = self.i + 1
        if first then
            return { t = "bol" }
        end
        return { t = "char", c = "^" }
    end
    if c == "$" then
        self.i = self.i + 1
        if self:eof() or self:at_alt() or self:at_close() then
            return { t = "eol" }
        end
        return { t = "char", c = "$" }
    end
    if c == "." then
        self.i = self.i + 1
        return { t = "any" }
    end
    if c == "[" then
        return self:parse_bracket()
    end
    if self:look(2) == "\\(" then
        return self:parse_group(2)
    end
    if c == "\\" then
        return self:parse_escape()
    end
    self.i = self.i + 1
    return { t = "char", c = c }
end

local function set_matches(node, b, icase)
    local hit = false
    for _, item in ipairs(node.items) do
        if item.kind == "char" then
            if item.b == b or (icase and lower_byte(item.b) == lower_byte(b)) then
                hit = true
            end
        elseif item.kind == "range" then
            if b >= item.lo and b <= item.hi then
                hit = true
            elseif icase then
                local low, up = lower_byte(b), upper_byte(b)
                if (low >= item.lo and low <= item.hi) or (up >= item.lo and up <= item.hi) then
                    hit = true
                end
            end
        elseif item.fn(b) then
            hit = true
        end
        if hit then
            break
        end
    end
    if node.neg then
        return not hit
    end
    return hit
end

local match_alt

local function match_node(st, node, pos, cont)
    st.steps = st.steps + 1
    if st.steps > st.budget then
        return false
    end
    local s = st.s
    local t = node.t
    if t == "char" then
        local c = s:sub(pos, pos)
        if c == "" then
            return false
        end
        if c == node.c or (st.icase and c:lower() == node.c:lower()) then
            return cont(pos + 1)
        end
        return false
    elseif t == "any" then
        if pos > #s then
            return false
        end
        return cont(pos + 1)
    elseif t == "set" then
        if pos > #s then
            return false
        end
        if set_matches(node, s:byte(pos), st.icase) then
            return cont(pos + 1)
        end
        return false
    elseif t == "bol" then
        if pos == 1 then
            return cont(pos)
        end
        return false
    elseif t == "eol" then
        if pos == #s + 1 then
            return cont(pos)
        end
        return false
    elseif t == "wordb" then
        if is_word_at(s, pos - 1) ~= is_word_at(s, pos) then
            return cont(pos)
        end
        return false
    elseif t == "nwordb" then
        if is_word_at(s, pos - 1) == is_word_at(s, pos) then
            return cont(pos)
        end
        return false
    elseif t == "wstart" then
        if is_word_at(s, pos) and not is_word_at(s, pos - 1) then
            return cont(pos)
        end
        return false
    elseif t == "wend" then
        if is_word_at(s, pos - 1) and not is_word_at(s, pos) then
            return cont(pos)
        end
        return false
    elseif t == "group" then
        local saved = st.caps[node.n]
        local frame = { start = pos }
        st.caps[node.n] = frame
        local ok = match_alt(st, node.alt, pos, function(p)
            local previous = frame.stop
            frame.stop = p
            if cont(p) then
                return true
            end
            frame.stop = previous
            return false
        end)
        if not ok then
            st.caps[node.n] = saved
        end
        return ok
    elseif t == "backref" then
        local cap = st.caps[node.n]
        if not cap or not cap.stop then
            return false
        end
        local text = s:sub(cap.start, cap.stop - 1)
        local candidate = s:sub(pos, pos + #text - 1)
        if #candidate < #text then
            return false
        end
        if candidate == text or (st.icase and candidate:lower() == text:lower()) then
            return cont(pos + #text)
        end
        return false
    elseif t == "rep" then
        local function step(at, count)
            if count < node.max then
                local advanced = match_node(st, node.node, at, function(p)
                    if p == at then
                        if count + 1 >= node.min then
                            return cont(p)
                        end
                        return false
                    end
                    return step(p, count + 1)
                end)
                if advanced then
                    return true
                end
            end
            if count >= node.min then
                return cont(at)
            end
            return false
        end
        return step(pos, 0)
    end
    return false
end

local function match_seq(st, seq, index, pos, cont)
    if index > #seq then
        return cont(pos)
    end
    return match_node(st, seq[index], pos, function(p)
        return match_seq(st, seq, index + 1, p, cont)
    end)
end

match_alt = function(st, alt, pos, cont)
    for _, seq in ipairs(alt) do
        if match_seq(st, seq, 1, pos, cont) then
            return true
        end
    end
    return false
end

local function copy_caps(caps)
    local out = {}
    for n, cap in pairs(caps) do
        if cap.stop then
            out[n] = { start = cap.start, stop = cap.stop }
        end
    end
    return out
end

local Prog = {}
Prog.__index = Prog

function Prog:find(s, init)
    s = tostring(s)
    init = init or 1
    if self.literal then
        local text = self.literal
        if self.icase then
            local from, to = s:lower():find(text:lower(), init, true)
            return from, to
        end
        local from, to = s:find(text, init, true)
        return from, to
    end
    local st = { s = s, icase = self.icase, caps = {}, steps = 0, budget = 20000 }
    local last = #s + 1
    for start = init, last do
        st.caps = {}
        st.steps = 0
        local best, best_caps
        match_alt(st, self.alt, start, function(p)
            if not best or p > best then
                best = p
                best_caps = copy_caps(st.caps)
            end
            return false
        end)
        if best then
            return start, best - 1, best_caps
        end
        if self.anchored then
            return nil
        end
    end
    return nil
end

function Prog:matches(s)
    return self:find(s, 1) ~= nil
end

local function literal_text(alt)
    if #alt ~= 1 then
        return nil
    end
    local out = {}
    for _, node in ipairs(alt[1]) do
        if node.t ~= "char" then
            return nil
        end
        out[#out + 1] = node.c
    end
    if #out == 0 then
        return nil
    end
    return table.concat(out)
end

local function anchored(alt)
    for _, seq in ipairs(alt) do
        if not seq[1] or seq[1].t ~= "bol" then
            return false
        end
    end
    return true
end

function Regex.compile(pattern, opts)
    opts = opts or {}
    local mode = opts.mode == "ere" and "ere" or "bre"
    local parser = new_parser(tostring(pattern), mode)
    local ok, alt = pcall(function()
        local parsed = parser:parse_alt()
        if not parser:eof() then
            parser:fail("Unmatched ) or \\)")
        end
        return parsed
    end)
    if not ok then
        return nil, type(alt) == "table" and alt.regex or tostring(alt)
    end
    return setmetatable({
        alt = alt,
        icase = opts.icase and true or false,
        groups = parser.groups,
        literal = literal_text(alt),
        anchored = anchored(alt),
    }, Prog)
end

function Regex.literal(text, opts)
    opts = opts or {}
    return setmetatable({
        alt = {},
        icase = opts.icase and true or false,
        literal = tostring(text),
        anchored = false,
    }, Prog)
end

Regex.ctype = ctype

return Regex
