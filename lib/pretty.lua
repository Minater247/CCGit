local Date = loadModule("lib.date")
local Mailmap = loadModule("lib.mailmap")

local Pretty = {}

local function short_oids(oids, length)
    local out = {}
    for _, oid in ipairs(oids) do
        out[#out + 1] = oid:sub(1, length)
    end
    return table.concat(out, " ")
end

local function mapped(map, ident)
    if not map then
        return ident
    end
    local name, email = Mailmap.lookup(map, ident.name, ident.email)
    return { name = name, email = email, time = ident.time, zone = ident.zone }
end

function Pretty.placeholders(commit, map, abbrev)
    abbrev = abbrev or 7
    local author = commit.author_ident
    local committer = commit.committer_ident
    local mapped_author = mapped(map, author)
    local mapped_committer = mapped(map, committer)
    return {
        H = commit.oid,
        h = commit.oid:sub(1, abbrev),
        T = commit.tree,
        t = commit.tree:sub(1, abbrev),
        P = table.concat(commit.parents, " "),
        p = short_oids(commit.parents, abbrev),
        an = author.name,
        ae = author.email,
        aN = mapped_author.name,
        aE = mapped_author.email,
        at = tostring(author.time),
        ad = Date.format_ident(author.time, author.zone),
        ai = Date.format_iso(author.time, author.zone),
        cn = committer.name,
        ce = committer.email,
        cN = mapped_committer.name,
        cE = mapped_committer.email,
        ct = tostring(committer.time),
        cd = Date.format_ident(committer.time, committer.zone),
        ci = Date.format_iso(committer.time, committer.zone),
        s = commit.subject,
        f = (commit.subject:gsub("[^%w%.]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")),
        b = commit.message:match("^.-\n\n(.*)$") or "",
        B = commit.message,
        n = "\n",
    }
end

function Pretty.expand(format, commit, map, abbrev)
    local values = Pretty.placeholders(commit, map, abbrev)
    local out = {}
    local i = 1
    while i <= #format do
        local c = format:sub(i, i)
        if c ~= "%" then
            out[#out + 1] = c
            i = i + 1
        elseif format:sub(i + 1, i + 1) == "%" then
            out[#out + 1] = "%"
            i = i + 2
        elseif format:sub(i + 1, i + 1) == "x" and format:sub(i + 2, i + 3):match("^%x%x$") then
            out[#out + 1] = string.char(tonumber(format:sub(i + 2, i + 3), 16))
            i = i + 4
        else
            local two = format:sub(i + 1, i + 2)
            local one = format:sub(i + 1, i + 1)
            if values[two] then
                out[#out + 1] = values[two]
                i = i + 3
            elseif values[one] then
                out[#out + 1] = values[one]
                i = i + 2
            else
                out[#out + 1] = c
                i = i + 1
            end
        end
    end
    return table.concat(out)
end

return Pretty
