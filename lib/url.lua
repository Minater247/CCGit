local URL = {}

function URL.repo_name(url)
    local name = url:gsub("/+$", ""):match("([^/]+)$") or "repo"
    return (name:gsub("%.git$", ""))
end

function URL.normalize_clone(url)
    if url:match("^https?://") then
        return url
    end
    if url:match("^%w[%w+.-]*://") or url:match("^[^/]+@[^/]+:") then
        error("clone currently supports HTTP(S) URLs only")
    end
    if url:match("^[%w.-]+%.[%w-]+/.+") or url:match("^localhost[:/].+") then
        return "https://" .. url
    end
    error("clone currently supports HTTP(S) URLs only")
end

function URL.resolve_submodule(parent, child)
    if child:match("^https?://") or child:match("^[%w.-]+%.[%w-]+/.+") then
        return URL.normalize_clone(child)
    end
    if not child:match("^%.?%./") then
        return URL.normalize_clone(child)
    end
    local origin, path = parent:match("^(https?://[^/]+)(/.*)$")
    if not origin then
        error("cannot resolve relative submodule URL: " .. child)
    end
    local parts = {}
    for part in (path .. "/" .. child):gmatch("[^/]+") do
        if part == ".." then
            if #parts == 0 then error("cannot resolve relative submodule URL: " .. child) end
            parts[#parts] = nil
        elseif part ~= "." and part ~= "" then
            parts[#parts + 1] = part
        end
    end
    return origin .. "/" .. table.concat(parts, "/")
end

return URL
