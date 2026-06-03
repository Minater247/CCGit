local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")

local ShowBranch = {}

local function commit_subject(git_dir, oid)
    local kind, content = Objects.read_loose(git_dir, oid)
    if kind ~= "commit" then
        return ""
    end
    return Objects.parse_commit(content).message:match("([^\n]+)") or ""
end

function ShowBranch.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local list = false
    for _, arg in ipairs(args or {}) do
        if arg == "--list" then
            list = true
        elseif arg:sub(1, 1) == "-" then
            error("unsupported show-branch option: " .. arg)
        end
    end
    if not list and #(args or {}) == 0 then
        list = true
    end
    if list then
        local current = Refs.current_branch(git_dir)
        local rows = {}
        for _, ref in ipairs(Refs.collect(git_dir)) do
            local branch = ref.name:match("^refs/heads/(.+)$")
            if branch then
                rows[#rows + 1] = { branch = branch, oid = ref.oid }
            end
        end
        table.sort(rows, function(a, b)
            if a.branch == current then return true end
            if b.branch == current then return false end
            return a.branch < b.branch
        end)
        for _, row in ipairs(rows) do
            local mark = row.branch == current and "*" or " "
            print(mark .. " [" .. row.branch .. "] " .. commit_subject(git_dir, row.oid))
        end
    end
end

function ShowBranch.cli(argv, env)
    ShowBranch.run(argv, env.cwd)
end

return ShowBranch
