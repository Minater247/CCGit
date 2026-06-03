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

return URL
