local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Pattern = loadModule("lib.pattern")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local Replace = {}

function Replace.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local force = false
    local delete = false
    local list = #args == 0
    local format = "short"
    local values = {}
    local i = 1
    while i <= #(args or {}) do
        local arg = args[i]
        if arg == "-f" or arg == "--force" then
            force = true
        elseif arg == "-d" or arg == "--delete" then
            delete = true
        elseif arg == "-l" or arg == "--list" then
            list = true
        elseif arg == "--format" then
            format = args[i + 1] or format
            i = i + 1
        elseif arg:match("^%-%-format=") then
            format = arg:match("=(.+)$")
        elseif arg == "--edit" or arg == "--graft" or arg == "--convert-graft-file" then
            error("unsupported replace option: " .. arg)
        elseif arg:sub(1, 1) ~= "-" then
            values[#values + 1] = arg
        end
        i = i + 1
    end
    if delete then
        for _, rev in ipairs(values) do
            local oid = Revision.resolve(git_dir, rev)
            FS.delete(FS.path_join(git_dir, "refs", "replace", oid))
            print("Deleted replace ref '" .. oid .. "'")
        end
        return
    end
    if list then
        local rows = {}
        for _, ref in ipairs(Refs.collect(git_dir)) do
            local oid = ref.name:match("^refs/replace/(%x+)$")
            if oid and (#values == 0 or oid:match(Pattern.glob_to_pattern(values[1]))) then
                rows[#rows + 1] = { oid = oid, replacement = ref.oid }
            end
        end
        table.sort(rows, function(a, b) return a.oid < b.oid end)
        for _, row in ipairs(rows) do
            if format == "medium" then
                print(row.oid .. " -> " .. row.replacement)
            elseif format == "long" then
                local kind = Objects.read_loose(git_dir, row.oid)
                local repl_kind = Objects.read_loose(git_dir, row.replacement)
                print(row.oid .. " (" .. kind .. ") -> " .. row.replacement .. " (" .. repl_kind .. ")")
            elseif format == "short" then
                print(row.oid)
            else
                error("invalid replace format: " .. tostring(format))
            end
        end
        return
    end
    if #values ~= 2 then
        error("usage: git replace [-f] <object> <replacement>")
    end
    local object = Revision.resolve(git_dir, values[1])
    local replacement = Revision.resolve(git_dir, values[2])
    local kind = Objects.read_loose(git_dir, object)
    local repl_kind = Objects.read_loose(git_dir, replacement)
    if kind ~= repl_kind and not force then
        error("Objects must be of the same type")
    end
    local ref_path = FS.path_join(git_dir, "refs", "replace", object)
    if FS.exists(ref_path) and not force then
        error("replace ref already exists for " .. object)
    end
    FS.write_file(ref_path, replacement .. "\n")
end

function Replace.cli(argv, env)
    Replace.run(argv, env.cwd)
end

return Replace
