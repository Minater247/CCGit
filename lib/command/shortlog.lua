local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")

local Shortlog = {}

function Shortlog.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd or ".")
    local oid = Revision.resolve(git_dir, args[1] or "HEAD")
    local authors = {}
    local order = {}
    while oid and oid ~= "" do
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "commit" then break end
        local author = content:match("\nauthor ([^\n<]+)%s*<") or content:match("^author ([^\n<]+)%s*<") or "unknown"
        author = author:gsub("%s+$", "")
        local commit = Objects.parse_commit(content)
        if not authors[author] then
            authors[author] = {}
            order[#order + 1] = author
        end
        authors[author][#authors[author] + 1] = commit.message:match("([^\n]+)") or ""
        oid = commit.parents[1]
    end
    table.sort(order)
    for index, author in ipairs(order) do
        local subjects = authors[author]
        if index > 1 then
            print("")
        end
        print(author .. " (" .. tostring(#subjects) .. "):")
        for _, subject in ipairs(subjects) do
            print("      " .. subject)
        end
    end
end

function Shortlog.cli(argv, env)
    Shortlog.run(argv, env.cwd)
end

return Shortlog
