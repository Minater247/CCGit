local FS = loadModule("lib.fs")
local Path = loadModule("lib.path")

local CountObjects = {}

local function human_size(kilobytes)
    if kilobytes == 0 then
        return "0 bytes"
    end
    return string.format("%.2f KiB", kilobytes)
end

function CountObjects.run(args, cwd)
    if type(args) == "string" and cwd == nil then
        cwd = args
        args = {}
    end
    args = args or {}
    local _, git_dir = Path.require_repo(cwd)
    local verbose = false
    local human = false
    for _, arg in ipairs(args) do
        if arg == "-v" or arg == "--verbose" then
            verbose = true
        elseif arg == "-H" or arg == "--human-readable" then
            human = true
        elseif arg:match("^%-") then
            if arg:find("v", 1, true) then verbose = true end
            if arg:find("H", 1, true) then human = true end
        end
    end
    local count = 0
    local garbage = 0
    local obj_root = FS.path_join(git_dir, "objects")
    for _, dir in ipairs(FS.list(obj_root)) do
        if dir:match("^%x%x$") then
            for _, name in ipairs(FS.list(FS.path_join(obj_root, dir))) do
                local file = FS.path_join(obj_root, dir, name)
                if name:match("^%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x$") then
                    count = count + 1
                else
                    garbage = garbage + 1
                end
            end
        end
    end
    local pack_count = 0
    local pack_size = 0
    local pack_dir = FS.path_join(obj_root, "pack")
    if FS.exists(pack_dir) then
        for _, name in ipairs(FS.list(pack_dir)) do
            if name:match("%.pack$") then
                pack_count = pack_count + 1
                pack_size = pack_size + #FS.read_file(FS.path_join(pack_dir, name))
            end
        end
    end
    local loose_kb = count * 4
    local pack_kb = math.floor((pack_size + 1023) / 1024)
    local garbage_kb = garbage * 4
    if verbose then
        print("count: " .. tostring(count))
        print("size: " .. (human and human_size(loose_kb) or tostring(loose_kb)))
        print("in-pack: 0")
        print("packs: " .. tostring(pack_count))
        print("size-pack: " .. (human and human_size(pack_kb) or tostring(pack_kb)))
        print("prune-packable: 0")
        print("garbage: " .. tostring(garbage))
        print("size-garbage: " .. (human and human_size(garbage_kb) or tostring(garbage_kb)))
    else
        print(tostring(count) .. " objects, " .. tostring(loose_kb) .. " kilobytes")
    end
end

function CountObjects.cli(argv, env)
    return CountObjects.run(argv, env.cwd)
end

return CountObjects
