local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Revision = loadModule("lib.revision")
local Tree = loadModule("lib.tree")
local Util = loadModule("lib.util")

local ReadTree = {}

local function prefixed_index(index, prefix)
    if not prefix or prefix == "" then
        return index
    end
    prefix = Util.normalize_path(prefix):gsub("/$", "")
    local out = {}
    for path, entry in pairs(index) do
        out[prefix .. "/" .. path] = entry
    end
    return out
end

local function parse_args(args)
    local opts = { trees = {}, prefix = "" }
    local i = 1
    while i <= #args do
        local arg = args[i]
        if arg == "-u" then
            opts.update_worktree = true
        elseif arg == "-i" then
            opts.ignore_worktree = true
        elseif arg == "-m" then
            opts.merge = true
        elseif arg == "--reset" then
            opts.reset = true
        elseif arg == "--empty" then
            opts.empty = true
        elseif arg == "-n" or arg == "--dry-run" then
            opts.dry_run = true
        elseif arg == "-v" or arg == "--verbose" then
            opts.verbose = true
        elseif arg == "--aggressive" then
            opts.aggressive = true
        elseif arg == "--prefix" then
            i = i + 1
            opts.prefix = args[i] or ""
        elseif arg:match("^%-%-prefix=") then
            opts.prefix = arg:match("=(.*)$") or ""
        elseif arg:sub(1, 1) ~= "-" then
            opts.trees[#opts.trees + 1] = arg
        end
        i = i + 1
    end
    return opts
end

function ReadTree.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local opts = parse_args(args)
    local old_index = Objects.read_index(git_dir)

    if opts.empty then
        if not opts.dry_run then
            Objects.write_index(git_dir, {}, repo)
        end
        return
    end
    if #opts.trees == 0 then
        error("usage: git read-tree [--empty] [--reset] [-u] [--prefix=<prefix>] <tree-ish>", 0)
    end
    if #opts.trees > 1 then
        if not (opts.merge or opts.reset) then
            error("fatal: just how do you expect me to merge " .. #opts.trees .. " trees?", 0)
        end
        error("fatal: ccgit read-tree cannot merge more than one tree yet", 0)
    end
    if opts.merge and not opts.reset and Objects.has_unmerged(old_index) then
        error("error: you need to resolve your current index first", 0)
    end

    local new_index = prefixed_index(
        Tree.to_index(git_dir, Revision.resolve_tree(git_dir, opts.trees[1]), "", {}),
        opts.prefix
    )
    if opts.dry_run then
        return
    end
    if opts.update_worktree and not opts.ignore_worktree then
        Tree.write_index_to_worktree(repo, git_dir, old_index, new_index, nil, {
            operation = "read-tree",
            force = opts.reset,
        })
    else
        Objects.write_index(git_dir, new_index, repo)
    end
end

function ReadTree.cli(argv, env)
    ReadTree.run(argv, env.cwd)
end

return ReadTree
