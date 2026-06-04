local INSTALLER_VERSION = "0.1"
local RAW_URL = "https://raw.githubusercontent.com/Minater247/CCGit/refs/heads/main/"
local COMPRESSED_URL = "https://minater247.github.io/CCGit/"
local MANIFEST = "git.idx"

local install_dir = "/git"
local use_compressed = true

local function usage()
    print("CCGit Installer v" .. INSTALLER_VERSION)
    print("usage: git_installer [--dir <path>] [--compressed|--no-compressed]")
end

local function parseArgs(args)
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "--dir" then
            i = i + 1
            if not args[i] then
                error("--dir requires a path", 0)
            end
            install_dir = args[i]
        elseif arg:match("^%-%-dir=") then
            install_dir = arg:match("=(.*)$")
        elseif arg == "--compressed" then
            use_compressed = true
        elseif arg == "--no-compressed" then
            use_compressed = false
        elseif arg == "-h" or arg == "--help" then
            usage()
            return false
        else
            error("unknown option: " .. tostring(arg), 0)
        end
        i = i + 1
    end
    return true
end

local function httpGet(url)
    local response, err = http.get(url)
    if not response then
        return nil, err or "http.get failed"
    end
    local data = response.readAll()
    response.close()
    return data
end

local function writeFile(path, data)
    local dir = fs.getDir(path)
    if dir and dir ~= "" then
        fs.makeDir(dir)
    end
    local file, err = fs.open(path, "wb")
    if not file then
        return false, err
    end
    file.write(data)
    file.close()
    return true
end

local function fetch(rel)
    if use_compressed then
        local data = httpGet(COMPRESSED_URL .. rel)
        if data then
            return data
        end
    end
    local data, err = httpGet(RAW_URL .. rel)
    if not data then
        error(("failed to download %s: %s"):format(rel, tostring(err)), 0)
    end
    return data
end

local function parseManifest(text)
    local files = {}
    local stack = {}
    for raw in tostring(text or ""):gmatch("[^\r\n]+") do
        if raw ~= "" then
            local depth = 0
            while raw:sub(depth + 1, depth + 1) == "\t" do
                depth = depth + 1
            end
            local name = raw:sub(depth + 1)
            for i = #stack, depth + 1, -1 do
                stack[i] = nil
            end
            if name:sub(-1) == "/" then
                stack[depth + 1] = name:sub(1, -2)
            else
                local parts = {}
                for i = 1, depth do
                    parts[#parts + 1] = stack[i]
                end
                parts[#parts + 1] = name
                files[#files + 1] = table.concat(parts, "/")
            end
        end
    end
    return files
end

local function install()
    print("Installing CCGit to " .. install_dir)
    local files = parseManifest(fetch(MANIFEST))
    for i = 1, #files do
        local rel = files[i]
        print(("[%d/%d] %s"):format(i, #files, rel))
        local ok, err = writeFile(fs.combine(install_dir, rel), fetch(rel))
        if not ok then
            error(("failed to write %s: %s"):format(rel, tostring(err)), 0)
        end
    end
    print("Done.")
end

if parseArgs({ ... }) then
    install()
end
