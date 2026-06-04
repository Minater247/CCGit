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

function ReadTree.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local update_worktree = false
    local reset = false
    local prefix = ""
    local trees = {}
    for _, arg in ipairs(args) do
        if arg == "-u" then
            update_worktree = true
        elseif arg == "--reset" then
            reset = true
        elseif arg == "-m" then
            error("unsupported read-tree merge")
        elseif arg:match("^%-%-prefix=") then
            prefix = arg:match("=(.*)$") or ""
        elseif arg:sub(1, 1) ~= "-" then
            trees[#trees + 1] = arg
        end
    end
    if #trees ~= 1 then
        error("usage: git read-tree [--prefix=<prefix>] [-u] <tree-ish>")
    end
    if reset and prefix ~= "" then
        error("read-tree --reset cannot be combined with --prefix")
    end
    local old_index = Objects.read_index(git_dir)
    local new_index = prefixed_index(Tree.to_index(git_dir, Revision.resolve_tree(git_dir, trees[1]), "", {}), prefix)
    if update_worktree then
        Tree.write_index_to_worktree(repo, git_dir, old_index, new_index, nil, { operation = "read-tree" })
    else
        Objects.write_index(git_dir, new_index, repo)
    end
end

function ReadTree.cli(argv, env)
    ReadTree.run(argv, env.cwd)
end

return ReadTree
