local Credential = loadModule("lib.credential")
local Decode = loadModule("lib.decode")
local Objects = loadModule("lib.objects")
local Progress = loadModule("lib.progress")
local Protocol = loadModule("lib.protocol")
local Refs = loadModule("lib.refs")
local URL = loadModule("lib.url")

local Fetch = {}

local function merge_headers(base, extra)
    local out = {}
    for k, v in pairs(base or {}) do
        out[k] = v
    end
    for k, v in pairs(extra or {}) do
        out[k] = v
    end
    return out
end

local function add_commit_haves(git_dir, oid, out, seen, limit)
    if not oid or oid == "" or seen[oid] or #out >= limit then
        return
    end
    local ok, kind, content = pcall(Objects.read_loose, git_dir, oid)
    if not ok then
        return
    end
    if kind == "tag" then
        local target = content:match("^object (%x+)")
        add_commit_haves(git_dir, target, out, seen, limit)
        return
    end
    if kind ~= "commit" then
        return
    end
    seen[oid] = true
    out[#out + 1] = oid
    local commit = Objects.parse_commit(content)
    for _, parent in ipairs(commit.parents) do
        add_commit_haves(git_dir, parent, out, seen, limit)
        if #out >= limit then
            return
        end
    end
end

function Fetch.collect_haves(git_dir, limit)
    local out = {}
    local seen = {}
    limit = limit or 512
    add_commit_haves(git_dir, Refs.head_oid(git_dir), out, seen, limit)
    for _, ref in ipairs(Refs.collect(git_dir)) do
        add_commit_haves(git_dir, ref.oid, out, seen, limit)
        if #out >= limit then
            break
        end
    end
    return out
end

function Fetch.fetch_pack(url, opts, git_dir)
    opts = opts or {}
    url = URL.normalize_clone(url)
    local progress = opts.progress or Progress.new({ quiet = opts.quiet })
    local transport = opts.transport or Protocol.default_transport()
    local clean_url, auth_headers = Credential.auth_for_url(url)
    local base = clean_url:gsub("/+$", "")
    local info = transport.get(base .. "/info/refs?service=git-upload-pack", merge_headers(auth_headers, {
        ["Git-Protocol"] = "version=1",
    }))
    local refs = Protocol.parse_info_refs(info)
    local want_oids = {}
    local seen = {}
    for ref, oid in pairs(refs) do
        if (ref:match("^refs/heads/") or ref:match("^refs/tags/")) and not seen[oid] then
            want_oids[#want_oids + 1] = oid
            seen[oid] = true
        end
    end
    table.sort(want_oids)
    if #want_oids == 0 then
        error("remote did not advertise any fetchable refs")
    end
    local wants = {}
    wants[#wants + 1] = Protocol.pkt_line("want " .. want_oids[1] .. " side-band-64k ofs-delta agent=ccgit/" .. (opts.version or "0.1.0") .. "\n")
    for i = 2, #want_oids do
        wants[#wants + 1] = Protocol.pkt_line("want " .. want_oids[i] .. "\n")
    end
    wants[#wants + 1] = Protocol.pkt_flush()
    local have_oids = opts.haves or (git_dir and Fetch.collect_haves(git_dir, opts.negotiation_limit)) or {}
    for _, oid in ipairs(have_oids) do
        wants[#wants + 1] = Protocol.pkt_line("have " .. oid .. "\n")
        Progress.maybe(progress)
    end
    wants[#wants + 1] = Protocol.pkt_line("done\n")
    local response = transport.post(base .. "/git-upload-pack", table.concat(wants), merge_headers(auth_headers, {
        ["Content-Type"] = "application/x-git-upload-pack-request",
        ["Accept"] = "application/x-git-upload-pack-result",
    }))
    local pack = Protocol.parse_sideband(response, progress)
    local entries = #pack > 0 and Decode.index_pack(pack, progress) or {}
    return refs, entries, pack, clean_url
end

return Fetch
