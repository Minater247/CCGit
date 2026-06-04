-- Builds the installer index for CCGit.

local index = { "git.lua" }

local function list(dir)
    if fs then
        local files = fs.list(dir)
        table.sort(files)
        return files
    end
    local handle = assert(io.popen("find " .. string.format("%q", dir) .. " -mindepth 1 -maxdepth 1 -print | sort"))
    local files = {}
    for line in handle:lines() do
        files[#files + 1] = line:match("([^/]+)$")
    end
    handle:close()
    return files
end

local function isDir(path)
    if fs then
        return fs.isDir(path)
    end
    local ok = os.execute("[ -d " .. string.format("%q", path) .. " ]")
    return ok == true or ok == 0
end

local function writeFile(path, data)
    if fs then
        local file = assert(fs.open(path, "w"))
        file.write(data)
        file.close()
        return
    end
    local file = assert(io.open(path, "wb"))
    file:write(data)
    file:close()
end

local function indexPath(dir, depth)
    local files = list(dir)
    for i = 1, #files do
        local path = dir .. "/" .. files[i]
        if isDir(path) then
            index[#index + 1] = string.rep("\t", depth) .. files[i] .. "/"
            indexPath(path, depth + 1)
        else
            index[#index + 1] = string.rep("\t", depth) .. files[i]
        end
    end
end

local function indexRoot(root)
    index[#index + 1] = root .. "/"
    indexPath(root, 1)
end

indexRoot("lib")

writeFile("git.idx", table.concat(index, "\n") .. "\n")
print("Index complete.")
