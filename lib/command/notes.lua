local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")

local Notes = {}

local function notes_index(git_dir, ref)
    local oid = Refs.read(git_dir, ref)
    if not oid or oid == "" then
        return {}
    end
    return Tree.to_index(git_dir, Revision.resolve_tree(git_dir, oid), "", {})
end

local function write_notes_index(git_dir, ref, index)
    local tree = Tree.from_index(git_dir, index, "")
    Refs.write(git_dir, ref, tree, "notes: update")
    return tree
end

function Notes.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local sub = args[1] or "list"
    local notes_ref = "refs/notes/commits"
    if sub == "--ref" then
        notes_ref = "refs/notes/" .. args[2]
        sub = args[3] or "list"
    elseif sub:match("^%-%-ref=") then
        notes_ref = "refs/notes/" .. sub:match("=(.+)$")
        sub = args[2] or "list"
    end
    local index = notes_index(git_dir, notes_ref)
    if sub == "list" then
        local rows = {}
        for object_oid, entry in pairs(index) do
            rows[#rows + 1] = entry.oid .. " " .. object_oid
        end
        table.sort(rows)
        for _, row in ipairs(rows) do print(row) end
        return
    end
    if sub == "show" then
        local object_oid = Revision.resolve(git_dir, args[2] or "HEAD")
        local entry = index[object_oid]
        if not entry then
            error("no note found for object " .. object_oid)
        end
        local kind, content = Objects.read_loose(git_dir, entry.oid)
        if kind ~= "blob" then error("note object is not a blob") end
        io.write(content)
        if content:sub(-1) ~= "\n" then io.write("\n") end
        return
    end
    if sub == "add" or sub == "append" then
        local message
        local force = false
        local object_arg
        local i = 2
        while i <= #args do
            local arg = args[i]
            if arg == "-m" then
                message = args[i + 1] or ""
                i = i + 1
            elseif arg:match("^%-m(.+)") then
                message = arg:match("^%-m(.+)")
            elseif arg == "-f" or arg == "--force" then
                force = true
            elseif arg:sub(1, 1) ~= "-" then
                object_arg = arg
            end
            i = i + 1
        end
        if not message then
            error("notes " .. sub .. " requires -m <msg>")
        end
        local object_oid = Revision.resolve(git_dir, object_arg or "HEAD")
        local old = index[object_oid]
        if old and sub == "add" and not force then
            error("Cannot add notes. Found existing notes for object " .. object_oid)
        end
        if old and sub == "append" then
            local _, old_content = Objects.read_loose(git_dir, old.oid)
            message = old_content:gsub("\n*$", "") .. "\n\n" .. message
        end
        if message:sub(-1) ~= "\n" then message = message .. "\n" end
        local note_oid = Objects.write_loose(git_dir, "blob", message)
        index[object_oid] = { mode = "100644", oid = note_oid, size = #message }
        write_notes_index(git_dir, notes_ref, index)
        return
    end
    if sub == "remove" or sub == "rm" then
        local removed = false
        for i = 2, #args do
            if args[i]:sub(1, 1) ~= "-" then
                local object_oid = Revision.resolve(git_dir, args[i])
                if index[object_oid] then
                    index[object_oid] = nil
                    removed = true
                end
            end
        end
        if #args == 1 then
            local object_oid = Revision.resolve(git_dir, "HEAD")
            if index[object_oid] then
                index[object_oid] = nil
                removed = true
            end
        end
        if removed then
            write_notes_index(git_dir, notes_ref, index)
        end
        return
    end
    error("unsupported notes subcommand: " .. tostring(sub))
end

function Notes.cli(argv, env)
    Notes.run(argv, env.cwd)
end

return Notes
