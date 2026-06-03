local Scope = loadModule("lib.scope")

local Repo = Scope.Repo
local FS = Scope.FS
local Util = Scope.Util
local Objects = Scope.Objects
local find_repo = Scope.find_repo
local resolve_from = Scope.resolve_from
local resolve_object = Scope.resolve_object
local resolve_tree = Scope.resolve_tree
local list_tree_entries = Scope.list_tree_entries

    local function tar_octal(value, width)
        local text = string.format("%0" .. tostring(width - 1) .. "o", value)
        return text:sub(-width + 1) .. "\0"
    end

    local function tar_header(path, size, mode, typeflag)
        local header = {}
        local function field(text, width)
            text = tostring(text or "")
            if #text > width then
                text = text:sub(1, width)
            end
            return text .. string.rep("\0", width - #text)
        end
        header[#header + 1] = field(path, 100)
        header[#header + 1] = tar_octal(tonumber(mode or "100644", 8) or 420, 8)
        header[#header + 1] = tar_octal(0, 8)
        header[#header + 1] = tar_octal(0, 8)
        header[#header + 1] = tar_octal(size, 12)
        header[#header + 1] = tar_octal(Util.unix_time(), 12)
        header[#header + 1] = "        "
        header[#header + 1] = typeflag or "0"
        header[#header + 1] = field("", 100)
        header[#header + 1] = "ustar\0"
        header[#header + 1] = "00"
        header[#header + 1] = field("", 32)
        header[#header + 1] = field("", 32)
        header[#header + 1] = tar_octal(0, 8)
        header[#header + 1] = tar_octal(0, 8)
        header[#header + 1] = field("", 155)
        header[#header + 1] = field("", 12)
        local block = table.concat(header)
        local sum = 0
        for i = 1, #block do
            sum = sum + string.byte(block, i)
        end
        local checksum = string.format("%06o\0 ", sum)
        return block:sub(1, 148) .. checksum .. block:sub(157)
    end

    local function pax_record(key, value)
        local body = key .. "=" .. value .. "\n"
        local len = #body + 2
        while true do
            local text = tostring(len) .. " " .. body
            if #text == len then
                return text
            end
            len = #text
        end
    end

    function Repo.archive(args, cwd)
        local _, git_dir = find_repo(cwd or ".")
        local output
        local treeish = "HEAD"
        local i = 1
        while i <= #(args or {}) do
            local arg = args[i]
            if arg == "-o" or arg == "--output" then
                output = args[i + 1]
                i = i + 1
            elseif arg:match("^%-%-output=") then
                output = arg:match("=(.+)$")
            elseif arg:sub(1, 1) ~= "-" then
                treeish = arg
            end
            i = i + 1
        end
        if not output then
            error("ccgit archive requires --output <file>")
        end
        local entries = {}
        local archive_oid, archive_kind, archive_content = resolve_object(git_dir, treeish)
        local tree_oid = archive_kind == "commit" and Objects.parse_commit(archive_content).tree or resolve_tree(git_dir, treeish)
        list_tree_entries(git_dir, tree_oid, "", true, entries)
        local parts = {}
        if archive_kind == "commit" then
            local pax = pax_record("comment", archive_oid)
            parts[#parts + 1] = tar_header("pax_global_header", #pax, "100644", "g")
            parts[#parts + 1] = pax
            local pad = (512 - (#pax % 512)) % 512
            if pad > 0 then
                parts[#parts + 1] = string.rep("\0", pad)
            end
        end
        for _, entry in ipairs(entries) do
            if entry.type ~= "tree" then
                local kind, content = Objects.read_loose(git_dir, entry.oid)
                if kind == "blob" then
                    parts[#parts + 1] = tar_header(entry.path, #content, entry.mode)
                    parts[#parts + 1] = content
                    local pad = (512 - (#content % 512)) % 512
                    if pad > 0 then
                        parts[#parts + 1] = string.rep("\0", pad)
                    end
                end
            end
        end
        parts[#parts + 1] = string.rep("\0", 1024)
        FS.write_file(resolve_from(cwd or ".", output), table.concat(parts))
    end

    function Repo.get_tar_commit_id()
        local data = io.read("*a") or ""
        local pos = 1
        while pos + 511 <= #data do
            local header = data:sub(pos, pos + 511)
            if header == string.rep("\0", 512) then
                return
            end
            local size_text = header:sub(125, 136):gsub("%z.*$", ""):gsub("%s+$", "")
            local size = tonumber(size_text, 8) or 0
            local typeflag = header:sub(157, 157)
            local content = data:sub(pos + 512, pos + 511 + size)
            if typeflag == "g" then
                local commit = content:match("%f[%d]%d+ comment=(%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x)")
                if commit then
                    print(commit)
                    return
                end
            end
            pos = pos + 512 + math.ceil(size / 512) * 512
        end
    end

return true
