local Credential = loadModule("lib.credential")
local Protocol = loadModule("lib.protocol")
local URL = loadModule("lib.url")

local LsRemote = {}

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

function LsRemote.run(args, opts)
    opts = opts or {}
    local url
    for _, arg in ipairs(args or {}) do
        if arg:sub(1, 1) ~= "-" then
            url = arg
            break
        end
    end
    if not url then
        error("usage: git ls-remote <repository>")
    end
    url = URL.normalize_clone(url)
    local transport = opts.transport or Protocol.default_transport()
    local clean_url, auth_headers = Credential.auth_for_url(url)
    local info = transport.get(clean_url:gsub("/+$", "") .. "/info/refs?service=git-upload-pack", merge_headers(auth_headers, {
        ["Git-Protocol"] = "version=1",
    }))
    local refs = Protocol.parse_info_refs(info)
    local rows = {}
    for ref, oid in pairs(refs) do
        rows[#rows + 1] = { ref = ref, oid = oid }
    end
    table.sort(rows, function(a, b) return a.ref < b.ref end)
    for _, row in ipairs(rows) do
        print(row.oid .. "\t" .. row.ref)
    end
end

function LsRemote.cli(argv)
    return LsRemote.run(argv)
end

return LsRemote
