local Mailmap = loadModule("lib.mailmap")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Pathspec = loadModule("lib.pathspec")
local Pretty = loadModule("lib.pretty")
local Refs = loadModule("lib.refs")
local Revwalk = loadModule("lib.revwalk")
local Tree = loadModule("lib.tree")

local RevList = {}

local function parse_args(args, git_dir, repo, cwd)
    local opts = { abbrev = 40 }
    local spec = {}
    local include = {}
    local exclude = {}
    local paths = {}
    local dashdash = false
    local i = 1
    while i <= #args do
        local arg = args[i]
        local inline = arg:match("^%-%-[%w%-]+=(.*)$")
        local flag = inline and arg:match("^(%-%-[%w%-]+)=") or arg
        if dashdash then
            paths[#paths + 1] = arg
        elseif arg == "--" then
            dashdash = true
        elseif flag == "--count" then
            opts.count = true
        elseif flag == "--parents" then
            opts.parents = true
        elseif flag == "--children" then
            opts.children = true
        elseif flag == "--objects" then
            opts.objects = true
        elseif flag == "--no-walk" then
            opts.no_walk = true
        elseif flag == "--do-walk" then
            opts.no_walk = false
        elseif flag == "--quiet" then
            opts.quiet = true
        elseif flag == "--abbrev-commit" then
            opts.abbrev = opts.abbrev == 40 and 7 or opts.abbrev
        elseif flag == "--no-abbrev-commit" or flag == "--no-abbrev" then
            opts.abbrev = 40
        elseif flag == "--abbrev" then
            opts.abbrev = tonumber(inline or args[i + 1])
            if not inline then
                i = i + 1
            end
        elseif flag == "--pretty" or flag == "--format" then
            local value = inline
            if not value and flag == "--format" then
                value = args[i + 1]
                i = i + 1
            end
            value = value or "medium"
            if value == "oneline" then
                opts.oneline = true
                opts.format = nil
            else
                opts.format = value:match("^format:(.*)$") or value
                opts.oneline = false
            end
        elseif arg:sub(1, 1) == "-" and arg ~= "-" then
            local used = Revwalk.option(spec, git_dir, arg, args[i + 1], include, exclude)
            if used == nil then
                error("error: unknown switch `" .. arg .. "'\n" ..
                    "usage: git rev-list [<options>] <commit>... [[--] <path>...]", 0)
            end
            i = i + used
        else
            if spec.negate then
                Revwalk.add_rev(git_dir, arg, exclude, include)
            else
                Revwalk.add_rev(git_dir, arg, include, exclude)
            end
        end
        i = i + 1
    end
    spec.include = include
    spec.exclude = exclude
    spec.paths = Pathspec.normalize(paths, repo, cwd)
    return opts, spec
end

local function object_lines(git_dir, commits, seen)
    local out = {}
    for _, commit in ipairs(commits) do
        local entries = {}
        Tree.list_entries(git_dir, commit.tree, "", true, entries)
        if not seen[commit.tree] then
            seen[commit.tree] = true
            out[#out + 1] = commit.tree .. " "
        end
        for _, entry in ipairs(entries) do
            if not seen[entry.oid] then
                seen[entry.oid] = true
                out[#out + 1] = entry.oid .. " " .. entry.path
            end
        end
    end
    return out
end

function RevList.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts, spec = parse_args(args, git_dir, repo, cwd)
    if #spec.include == 0 then
        local head = Refs.head_oid(git_dir)
        if not head or head == "" then
            error("fatal: your current branch does not have any commits yet", 0)
        end
        spec.include = { head }
    end
    local commits
    if opts.no_walk then
        commits = {}
        local cache = {}
        for _, oid in ipairs(spec.include) do
            local kind, content = Objects.read_loose(git_dir, oid)
            if kind == "commit" and not cache[oid] then
                cache[oid] = true
                local commit = Objects.parse_commit(content)
                commit.oid = oid
                commit.author_ident = Revwalk.ident(commit.author)
                commit.committer_ident = Revwalk.ident(commit.committer)
                commit.subject = (commit.message:match("^(.-)\n\n") or commit.message)
                    :gsub("%s*\n%s*", " "):gsub("^%s+", ""):gsub("%s+$", "")
                commits[#commits + 1] = commit
            end
        end
    else
        commits = Revwalk.walk(git_dir, spec)
    end
    if opts.quiet then
        return #commits > 0 and 0 or 1
    end
    if opts.count then
        print(tostring(#commits))
        return 0
    end
    local children = {}
    if opts.children then
        for _, commit in ipairs(commits) do
            for _, parent in ipairs(commit.parents) do
                children[parent] = children[parent] or {}
                table.insert(children[parent], commit.oid)
            end
        end
    end
    local map = Mailmap.load(repo, git_dir)
    for _, commit in ipairs(commits) do
        local line = commit.oid:sub(1, opts.abbrev)
        if opts.parents then
            for _, parent in ipairs(commit.parents) do
                line = line .. " " .. parent:sub(1, opts.abbrev)
            end
        end
        if opts.children then
            for _, child in ipairs(children[commit.oid] or {}) do
                line = line .. " " .. child:sub(1, opts.abbrev)
            end
        end
        if opts.oneline then
            print(line .. " " .. commit.subject)
        elseif opts.format then
            print("commit " .. line)
            print(Pretty.expand(opts.format, commit, map, opts.abbrev == 40 and 7 or opts.abbrev))
        else
            print(line)
        end
    end
    if opts.objects then
        for _, line in ipairs(object_lines(git_dir, commits, {})) do
            print(line)
        end
    end
    return 0
end

function RevList.cli(argv, env)
    return RevList.run(argv, env.cwd)
end

return RevList
