local FS = loadModule("lib.fs")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local MergeFile = {}

local function merge_file_contents(ours, base, theirs, labels, favor)
    if ours == theirs then
        return ours, 0
    end
    if ours == base then
        return theirs, 0
    end
    if theirs == base then
        return ours, 0
    end
    if favor == "ours" then
        return ours, 1
    end
    if favor == "theirs" then
        return theirs, 1
    end
    if favor == "union" then
        return ours:gsub("\n?$", "\n") .. theirs, 1
    end
    labels = labels or { "current", "base", "other" }
    local result = "<<<<<<< " .. labels[1] .. "\n"
        .. ours:gsub("\n?$", "\n")
        .. "=======\n"
        .. theirs:gsub("\n?$", "\n")
        .. ">>>>>>> " .. labels[3] .. "\n"
    return result, 1
end

function MergeFile.run(args, cwd)
    local _, git_dir = Path.find_repo(cwd or ".")
    local stdout = false
    local object_id = false
    local favor
    local labels = {}
    local paths = {}
    local i = 1
    while i <= #(args or {}) do
        local arg = args[i]
        if arg == "-p" or arg == "--stdout" then
            stdout = true
        elseif arg == "--object-id" then
            object_id = true
        elseif arg == "--ours" then
            favor = "ours"
        elseif arg == "--theirs" then
            favor = "theirs"
        elseif arg == "--union" then
            favor = "union"
        elseif arg == "-L" then
            labels[#labels + 1] = args[i + 1]
            i = i + 1
        elseif arg:match("^%-%-marker%-size=") or arg == "--diff3" or arg == "--zdiff3" then
            error("unsupported merge-file option: " .. arg)
        elseif arg ~= "-q" and arg ~= "--quiet" and arg:sub(1, 1) ~= "-" then
            paths[#paths + 1] = arg
        end
        i = i + 1
    end
    if #paths ~= 3 then
        error("usage: git merge-file [options] <current> <base> <other>")
    end
    local contents = {}
    if object_id then
        if not git_dir then
            _, git_dir = Path.require_repo(cwd or ".")
        end
        for n = 1, 3 do
            local oid = Revision.resolve(git_dir, paths[n])
            local kind, content = Objects.read_loose(git_dir, oid)
            if kind ~= "blob" then
                error(oid .. " is not a blob")
            end
            contents[n] = content
        end
    else
        for n = 1, 3 do
            contents[n] = FS.read_file(Path.resolve_from(cwd or ".", paths[n]))
        end
    end
    labels[1] = labels[1] or paths[1]
    labels[2] = labels[2] or paths[2]
    labels[3] = labels[3] or paths[3]
    local merged = merge_file_contents(contents[1], contents[2], contents[3], labels, favor)
    if object_id and not stdout then
        print(Objects.write_loose(git_dir, "blob", merged))
    elseif stdout or object_id then
        io.write(merged)
    else
        FS.write_file(Path.resolve_from(cwd or ".", paths[1]), merged)
    end
end

function MergeFile.cli(argv, env)
    return MergeFile.run(argv, env.cwd)
end

return MergeFile
