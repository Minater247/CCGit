local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Util = loadModule("lib.util")

local MkTree = {}

local function tree_from_mktree_entries(git_dir, entries, prefix)
    local children = {}
    for _, entry in ipairs(entries) do
        if prefix == "" or entry.path:sub(1, #prefix + 1) == prefix .. "/" then
            local rest = prefix == "" and entry.path or entry.path:sub(#prefix + 2)
            local head = rest:match("^([^/]+)/.+$")
            if head then
                children[head] = children[head] or { mode = "40000", children = true }
            elseif rest ~= "" then
                children[rest] = { mode = entry.mode, oid = entry.oid }
            end
        end
    end
    local rows = {}
    for name, entry in pairs(children) do
        if entry.children then
            local child_prefix = prefix == "" and name or (prefix .. "/" .. name)
            entry.oid = tree_from_mktree_entries(git_dir, entries, child_prefix)
        end
        rows[#rows + 1] = { name = name, mode = entry.mode, oid = entry.oid }
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    local parts = {}
    for _, entry in ipairs(rows) do
        parts[#parts + 1] = entry.mode .. " " .. entry.name .. "\0" .. Util.hex_to_bin(entry.oid)
    end
    return Objects.write_loose(git_dir, "tree", table.concat(parts))
end

function MkTree.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local nul = false
    local allow_missing = false
    for _, arg in ipairs(args or {}) do
        if arg == "-z" then
            nul = true
        elseif arg == "--missing" then
            allow_missing = true
        end
    end
    local data = io.read("*a") or ""
    local entries = {}
    local pattern = nul and "([^%z]+)" or "([^\n]+)"
    for line in data:gmatch(pattern) do
        line = line:gsub("\r$", "")
        if line ~= "" then
            local mode, kind, oid, path = line:match("^(%d+)%s+(%S+)%s+(%x+)%s+(.+)$")
            if not mode then
                error("input format error: " .. line)
            end
            if kind ~= "blob" and kind ~= "tree" and kind ~= "commit" then
                error("invalid object type " .. kind)
            end
            if not allow_missing then
                local actual = Objects.read_loose(git_dir, oid)
                if actual ~= kind then
                    error(oid .. " is not a " .. kind)
                end
            end
            entries[#entries + 1] = { mode = mode:gsub("^0", ""), kind = kind, oid = oid, path = Util.normalize_path(path) }
        end
    end
    print(tree_from_mktree_entries(git_dir, entries, ""))
end

function MkTree.cli(argv, env)
    MkTree.run(argv, env.cwd)
end

return MkTree
