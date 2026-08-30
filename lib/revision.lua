local ConfigStore = loadModule("lib.config_store")
local Date = loadModule("lib.date")
local Objects = loadModule("lib.objects")
local Reflog = loadModule("lib.reflog")
local Refs = loadModule("lib.refs")
local Util = loadModule("lib.util")

local Revision = {}

local function object_type(git_dir, oid)
    local kind = Objects.read_loose(git_dir, oid)
    return kind
end

local function peel_tag(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    while kind == "tag" do
        local tag = Objects.parse_tag(content)
        if not tag.object then
            error("unable to dereference tag " .. oid, 0)
        end
        oid = tag.object
        kind, content = Objects.read_loose(git_dir, oid)
    end
    return oid, kind, content
end

local function peel_to(git_dir, oid, want)
    if want == "object" then
        return oid
    end
    if want == "tag" then
        if object_type(git_dir, oid) ~= "tag" then
            error(oid .. " cannot be dereferenced to a tag", 0)
        end
        return oid
    end
    local peeled, kind, content = peel_tag(git_dir, oid)
    if want == "" then
        return peeled
    end
    if want == "commit" then
        if kind ~= "commit" then
            error(oid .. " cannot be dereferenced to a commit", 0)
        end
        return peeled
    end
    if want == "tree" then
        if kind == "commit" then
            return Objects.parse_commit(content).tree
        end
        if kind ~= "tree" then
            error(oid .. " cannot be dereferenced to a tree", 0)
        end
        return peeled
    end
    if want == "blob" then
        if kind ~= "blob" then
            error(oid .. " cannot be dereferenced to a blob", 0)
        end
        return peeled
    end
    error("unknown object type '" .. want .. "'", 0)
end

local function commit_at(git_dir, oid)
    local peeled, kind, content = peel_tag(git_dir, oid)
    if kind ~= "commit" then
        error(oid .. " cannot be dereferenced to a commit", 0)
    end
    return peeled, Objects.parse_commit(content)
end

local function nth_parent(git_dir, oid, n, label)
    local _, commit = commit_at(git_dir, oid)
    local parent = commit.parents[n]
    if not parent then
        error("unknown revision " .. label, 0)
    end
    return parent
end

local function commit_time(content)
    local when = content:match("\ncommitter .* (%d+) [%+%-]%d%d%d%d")
        or content:match("\nauthor .* (%d+) [%+%-]%d%d%d%d")
    return tonumber(when) or 0
end

local function message_matcher(text)
    local negate = false
    if text:sub(1, 2) == "!!" then
        text = text:sub(2)
    elseif text:sub(1, 2) == "!-" then
        negate = true
        text = text:sub(3)
    elseif text:sub(1, 1) == "!" then
        error("the '!' prefix in ':/" .. text .. "' is reserved; use ':/!!' to match a literal '!'", 0)
    end
    return function(message)
        local ok, found = pcall(string.find, message, text)
        if not ok then
            found = message:find(text, 1, true)
        end
        if negate then
            return found == nil
        end
        return found ~= nil
    end
end

local function insert_by_date(list, item)
    local i = 1
    while i <= #list and list[i].time >= item.time do
        i = i + 1
    end
    table.insert(list, i, item)
end

local function search_commits(git_dir, starts, text, label)
    local match = message_matcher(text)
    local seen = {}
    local pending = {}
    local function push(oid)
        if not oid or oid == "" or seen[oid] then
            return
        end
        seen[oid] = true
        local ok, kind, content = pcall(Objects.read_loose, git_dir, oid)
        if not ok then
            return
        end
        if kind == "tag" then
            push(Objects.parse_tag(content).object)
        elseif kind == "commit" then
            local commit = Objects.parse_commit(content)
            insert_by_date(pending, {
                oid = oid,
                time = commit_time(content),
                message = commit.message,
                parents = commit.parents,
            })
        end
    end
    for _, oid in ipairs(starts) do
        push(oid)
    end
    while #pending > 0 do
        local commit = table.remove(pending, 1)
        if match(commit.message) then
            return commit.oid
        end
        for _, parent in ipairs(commit.parents) do
            push(parent)
        end
    end
    error("unknown revision " .. label, 0)
end

local function all_starts(git_dir)
    local starts = {}
    local head = Refs.head_oid(git_dir)
    if head and head ~= "" then
        starts[#starts + 1] = head
    end
    for _, ref in ipairs(Refs.collect(git_dir)) do
        starts[#starts + 1] = ref.oid
    end
    return starts
end

local function tree_path_oid(git_dir, tree_oid, path, label)
    local current = tree_oid
    for part in path:gmatch("[^/]+") do
        local kind, content = Objects.read_loose(git_dir, current)
        if kind ~= "tree" then
            error("fatal: path '" .. path .. "' does not exist in '" .. label .. "'", 0)
        end
        local found
        for _, entry in ipairs(Objects.parse_tree(content)) do
            if entry.name == part then
                found = entry
                break
            end
        end
        if not found then
            error("fatal: path '" .. path .. "' does not exist in '" .. label .. "'", 0)
        end
        current = found.oid
    end
    return current
end

local function index_oid(git_dir, stage, path)
    local index = Objects.read_index(git_dir)
    local key = stage == 0 and path or (path .. "\0" .. tostring(stage))
    local entry = index[key]
    if entry then
        return entry.oid
    end
    if stage == 0 then
        for unmerged = 1, 3 do
            if index[path .. "\0" .. tostring(unmerged)] then
                error("fatal: path '" .. path .. "' is unmerged", 0)
            end
        end
        error("fatal: path '" .. path .. "' does not exist (neither on disk nor in the index)", 0)
    end
    error("fatal: path '" .. path .. "' does not exist in the index at stage " .. tostring(stage), 0)
end

local function local_path(path, opts)
    if path:sub(1, 2) == "./" or path:sub(1, 3) == "../" then
        local prefix = opts and opts.prefix or ""
        return Util.normalize_path((prefix == "" and "" or prefix .. "/") .. path)
    end
    return path
end

local function read_ref(git_dir, ref)
    local value = Refs.read(git_dir, ref)
    local hops = 0
    while value and value:match("^ref: ") and hops < 8 do
        value = Refs.read(git_dir, value:match("^ref: (.+)$"))
        hops = hops + 1
    end
    return value
end

function Revision.lookup_ref(git_dir, name)
    local candidates = {
        name,
        "refs/" .. name,
        "refs/tags/" .. name,
        "refs/heads/" .. name,
        "refs/remotes/" .. name,
        "refs/remotes/" .. name .. "/HEAD",
    }
    for _, ref in ipairs(candidates) do
        if Refs.valid_name(ref) then
            local oid = read_ref(git_dir, ref)
            if oid then
                return oid, ref
            end
        end
    end
    return nil
end

local function map_fetch_ref(git_dir, remote, ref)
    for _, spec in ipairs(ConfigStore.get_all(git_dir, "remote." .. remote .. ".fetch")) do
        local src, dst = spec:gsub("^%+", ""):match("^([^:]+):(.+)$")
        if src and dst then
            local src_prefix = src:match("^(.-)%*$")
            local dst_prefix = dst:match("^(.-)%*$")
            if src_prefix and dst_prefix then
                if ref:sub(1, #src_prefix) == src_prefix then
                    return dst_prefix .. ref:sub(#src_prefix + 1)
                end
            elseif src == ref then
                return dst
            end
        end
    end
    return nil
end

local function display_name(ref)
    return (ref:gsub("^refs/remotes/", ""):gsub("^refs/heads/", ""))
end

function Revision.upstream_ref(git_dir, branch)
    local remote = ConfigStore.branch_get(git_dir, branch, "remote")
    local merge = ConfigStore.branch_get(git_dir, branch, "merge")
    if not remote or not merge then
        return nil, nil, "no upstream configured for branch '" .. branch .. "'"
    end
    if remote == "." then
        return merge, display_name(merge)
    end
    local ref = map_fetch_ref(git_dir, remote, merge)
    if not ref then
        return nil, nil, "upstream branch '" .. merge .. "' not stored as a remote-tracking branch"
    end
    return ref, display_name(ref)
end

function Revision.push_ref(git_dir, branch)
    local remote = ConfigStore.branch_get(git_dir, branch, "pushRemote")
        or ConfigStore.get(git_dir, "remote.pushDefault")
    if not remote then
        return Revision.upstream_ref(git_dir, branch)
    end
    local merge = ConfigStore.branch_get(git_dir, branch, "merge") or ("refs/heads/" .. branch)
    if remote == "." then
        return merge, display_name(merge)
    end
    local ref = map_fetch_ref(git_dir, remote, merge)
        or ("refs/remotes/" .. remote .. "/" .. merge:gsub("^refs/heads/", ""))
    return ref, display_name(ref)
end

function Revision.nth_prior_checkout(git_dir, n)
    local entries = Reflog.entries(git_dir, "HEAD")
    local count = 0
    for i = #entries, 1, -1 do
        local from = entries[i].message:match("^checkout: moving from (.-) to ")
        if from then
            count = count + 1
            if count == n then
                return from
            end
        end
    end
    return nil
end

local function reflog_oid(git_dir, ref, n, label)
    local entries = Reflog.entries(git_dir, ref)
    if #entries == 0 then
        error("fatal: log for '" .. ref .. "' is empty", 0)
    end
    local entry = entries[#entries - n]
    if not entry then
        error(string.format("fatal: log for '%s' only has %d entries", ref, #entries), 0)
    end
    local _ = label
    return entry.new
end

local function reflog_at_time(git_dir, ref, when)
    local entries = Reflog.entries(git_dir, ref)
    if #entries == 0 then
        error("fatal: log for '" .. ref .. "' is empty", 0)
    end
    for i = #entries, 1, -1 do
        if entries[i].timestamp <= when then
            return entries[i].new
        end
    end
    return entries[1].old
end

local function resolve_name(git_dir, name)
    if name == "" then
        error("unknown revision " .. name, 0)
    end
    if name == "HEAD" then
        return Refs.head_oid(git_dir)
    end
    local oid = Revision.lookup_ref(git_dir, name)
    if oid then
        return oid
    end
    local described = name:match("%-%d+%-g(%x+)$")
    if described then
        name = described
    end
    if name:match("^%x+$") then
        if #name == 40 then
            return name
        end
        if #name >= 4 then
            local matches = Objects.resolve_prefix(git_dir, name)
            if #matches == 1 then
                return matches[1]
            end
            if #matches > 1 then
                error("short object ID " .. name .. " is ambiguous", 0)
            end
        end
    end
    error("unknown revision " .. name, 0)
end

local function branch_of(git_dir, name)
    if name == "HEAD" then
        local branch = Refs.current_branch(git_dir)
        if not branch then
            error("fatal: HEAD does not point to a branch", 0)
        end
        return branch
    end
    return (name:gsub("^refs/heads/", ""))
end

local function resolve_at(git_dir, name, mark, label)
    local nth = mark:match("^%-(%d+)$")
    if nth then
        if name ~= "" then
            error("unknown revision " .. label, 0)
        end
        local branch = Revision.nth_prior_checkout(git_dir, tonumber(nth))
        if not branch then
            error("fatal: could not resolve '" .. label .. "'", 0)
        end
        return resolve_name(git_dir, branch)
    end
    if name == "" then
        name = "HEAD"
    end
    if mark == "u" or mark == "upstream" or mark == "push" then
        local branch = branch_of(git_dir, name)
        local resolver = mark == "push" and Revision.push_ref or Revision.upstream_ref
        local ref, _, reason = resolver(git_dir, branch)
        if not ref then
            error("fatal: " .. reason, 0)
        end
        local oid = Refs.read(git_dir, ref)
        if not oid then
            error("fatal: upstream branch '" .. ref .. "' not stored as a remote-tracking branch", 0)
        end
        return oid
    end
    local ref = name
    if name ~= "HEAD" then
        local _, full = Revision.lookup_ref(git_dir, name)
        if not full then
            error("unknown revision " .. label, 0)
        end
        ref = full
    end
    local index = mark:match("^(%d+)$")
    if index then
        return reflog_oid(git_dir, ref, tonumber(index), label)
    end
    local when = Date.parse(mark)
    if when then
        return reflog_at_time(git_dir, ref, when)
    end
    error("unknown revision " .. label, 0)
end

local function split_at_mark(spec)
    local at = spec:find("@{", 1, true)
    if not at or spec:sub(-1) ~= "}" then
        return spec, nil
    end
    return spec:sub(1, at - 1), spec:sub(at + 2, -2)
end

local function resolve_base(git_dir, base, label)
    if base == "@" then
        base = "HEAD"
    end
    local name, mark = split_at_mark(base)
    if mark then
        return resolve_at(git_dir, name, mark, label)
    end
    return resolve_name(git_dir, base)
end

local function matching_brace(text, open)
    local depth = 0
    for i = open, #text do
        local c = text:sub(i, i)
        if c == "{" then
            depth = depth + 1
        elseif c == "}" then
            depth = depth - 1
            if depth == 0 then
                return i
            end
        end
    end
    return nil
end

local function apply_suffixes(git_dir, oid, suffixes, label)
    local pos = 1
    while pos <= #suffixes do
        local op = suffixes:sub(pos, pos)
        if op == "~" then
            local digits = suffixes:match("^(%d*)", pos + 1)
            pos = pos + 1 + #digits
            for _ = 1, (tonumber(digits) or 1) do
                oid = nth_parent(git_dir, oid, 1, label)
            end
        elseif op == "^" and suffixes:sub(pos + 1, pos + 1) == "{" then
            local close = matching_brace(suffixes, pos + 1)
            if not close then
                error("unknown revision " .. label, 0)
            end
            local want = suffixes:sub(pos + 2, close - 1)
            pos = close + 1
            if want:sub(1, 1) == "/" then
                oid = search_commits(git_dir, { oid }, want:sub(2), label)
            else
                oid = peel_to(git_dir, oid, want)
            end
        elseif op == "^" then
            local digits = suffixes:match("^(%d*)", pos + 1)
            pos = pos + 1 + #digits
            local n = tonumber(digits) or 1
            if n == 0 then
                oid = peel_to(git_dir, oid, "commit")
            else
                oid = nth_parent(git_dir, oid, n, label)
            end
        else
            error("unknown revision " .. label, 0)
        end
    end
    return oid
end

local function split_suffixes(spec)
    local depth = 0
    for i = 1, #spec do
        local c = spec:sub(i, i)
        if c == "{" then
            depth = depth + 1
        elseif c == "}" then
            depth = depth - 1
        elseif depth == 0 and i > 1 and (c == "~" or c == "^") then
            return spec:sub(1, i - 1), spec:sub(i)
        end
    end
    return spec, nil
end

local function split_path(spec)
    local depth = 0
    for i = 1, #spec do
        local c = spec:sub(i, i)
        if c == "{" then
            depth = depth + 1
        elseif c == "}" then
            depth = depth - 1
        elseif c == ":" and depth == 0 then
            return spec:sub(1, i - 1), spec:sub(i + 1)
        end
    end
    return spec, nil
end

function Revision.resolve(git_dir, rev, opts)
    rev = rev or "HEAD"
    opts = opts or {}
    if rev == "" then
        error("unknown revision " .. rev, 0)
    end
    if rev:sub(1, 1) == ":" then
        local rest = rev:sub(2)
        if rest:sub(1, 1) == "/" then
            return search_commits(git_dir, all_starts(git_dir), rest:sub(2), rev)
        end
        local stage, staged_path = rest:match("^([0-3]):(.*)$")
        if stage then
            return index_oid(git_dir, tonumber(stage), local_path(staged_path, opts))
        end
        return index_oid(git_dir, 0, local_path(rest, opts))
    end
    local base, path = split_path(rev)
    if path then
        local tree = peel_to(git_dir, Revision.resolve(git_dir, base, opts), "tree")
        path = local_path(path, opts)
        if path == "" then
            return tree
        end
        return tree_path_oid(git_dir, tree, path, base)
    end
    local name, suffixes = split_suffixes(rev)
    local oid = resolve_base(git_dir, name, rev)
    if suffixes then
        oid = apply_suffixes(git_dir, oid, suffixes, rev)
    end
    return oid
end

function Revision.resolve_object(git_dir, rev, opts)
    local oid = Revision.resolve(git_dir, rev or "HEAD", opts)
    local kind, content = Objects.read_loose(git_dir, oid)
    return oid, kind, content
end

function Revision.resolve_tree(git_dir, rev, opts)
    return peel_to(git_dir, Revision.resolve(git_dir, rev or "HEAD", opts), "tree")
end

function Revision.resolve_commit(git_dir, rev, opts)
    local oid = Revision.resolve(git_dir, rev or "HEAD", opts)
    if not oid or oid == "" then
        return oid
    end
    return peel_to(git_dir, oid, "commit")
end

return Revision
