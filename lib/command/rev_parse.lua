local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Revision = loadModule("lib.revision")

local RevParse = {}

function RevParse.run(args, cwd)
    local repo, git_dir = Path.require_repo(cwd)
    local short = false
    local verify = false
    local quiet = false
    local abbrev_ref = false
    local symbolic_full_name = false
    local rev = "HEAD"
    local rev_set = false
    for _, arg in ipairs(args) do
        if arg == "--short" then
            short = true
        elseif arg:match("^%-%-short=") then
            short = tonumber(arg:match("=(%d+)$")) or true
        elseif arg == "--verify" then
            verify = true
        elseif arg == "--quiet" or arg == "-q" then
            quiet = true
        elseif arg == "--abbrev-ref" then
            abbrev_ref = true
        elseif arg == "--symbolic-full-name" then
            symbolic_full_name = true
        elseif arg == "--show-toplevel" then
            print(repo)
            return nil, 0
        elseif arg == "--git-dir" then
            if git_dir == repo .. "/.git" then
                print(".git")
            else
                print(git_dir)
            end
            return nil, 0
        else
            rev = arg
            rev_set = true
        end
    end
    if verify and not rev_set then
        if quiet then
            return nil, 1
        end
        error("Needed a single revision", 0)
    end
    if abbrev_ref or symbolic_full_name then
        local ref = rev == "HEAD" and Refs.head_ref(git_dir) or nil
        if ref then
            print(abbrev_ref and (ref:gsub("^refs/heads/", "")) or ref)
            return nil, 0
        end
        if quiet then
            return nil, 1
        end
    end
    local ok, oid = pcall(Revision.resolve, git_dir, rev)
    if not ok then
        if quiet then
            return nil, 1
        end
        if tostring(oid):match("^unknown revision") then
            if verify then
                error("fatal: Needed a single revision", 0)
            end
            print(rev)
            error("fatal: ambiguous argument '" .. rev .. "': unknown revision or path not in the working tree.\n"
                .. "Use '--' to separate paths from revisions, like this:\n"
                .. "'git <command> [<revision>...] -- [<file>...]'", 0)
        end
        error(oid, 0)
    end
    if short == true then
        print(oid:sub(1, 7))
    elseif short then
        print(oid:sub(1, short))
    else
        print(oid)
    end
    return nil, 0
end

function RevParse.cli(argv, env)
    local _, code = RevParse.run(argv, env.cwd)
    return code
end

return RevParse
