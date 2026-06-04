local Color = loadModule("lib.color")
local Diff = loadModule("lib.command.diff")
local Objects = loadModule("lib.objects")
local Path = loadModule("lib.path")
local Progress = loadModule("lib.progress")
local Refs = loadModule("lib.refs")
local Tree = loadModule("lib.tree")

local Log = {}

local function parse_log_args(args)
    local opts = {
        limit = 20,
        oneline = false,
        format = nil,
        color = nil,
    }
    local i = 1
    while i <= #args do
        local arg = args[i]
        local n = arg:match("^%-(%d+)$")
        if n then
            opts.limit = tonumber(n)
        elseif arg == "-n" or arg == "--max-count" then
            opts.limit = tonumber(args[i + 1])
            i = i + 1
        elseif arg:match("^%-n%d+$") then
            opts.limit = tonumber(arg:sub(3))
        elseif arg:match("^%-%-max%-count=") then
            opts.limit = tonumber(arg:match("=(%d+)$"))
        elseif arg == "--oneline" then
            opts.oneline = true
        elseif arg == "--color" then
            opts.color = "always"
        elseif arg == "--no-color" then
            opts.color = "never"
        elseif arg:match("^%-%-color=") then
            opts.color = arg:match("=(.+)$")
        elseif arg == "--format" then
            opts.format = args[i + 1]
            i = i + 1
        else
            local fmt = arg:match("^%-%-format=(.+)$")
            if fmt then
                opts.format = fmt
            end
        end
        i = i + 1
    end
    return opts
end

local function format_log_line(fmt, oid, subject)
    return (fmt:gsub("%%H", oid):gsub("%%h", oid:sub(1, 7)):gsub("%%s", subject):gsub("%%x09", "\t"))
end

local function head_or_empty_error(git_dir)
    local oid = Refs.head_oid(git_dir)
    if not oid or oid == "" then
        error("fatal: your current branch '" .. (Refs.current_branch(git_dir) or "HEAD") .. "' does not have any commits yet", 0)
    end
    return oid
end

function Log.run(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local opts = parse_log_args(args)
    local use_color = Color.enabled(git_dir, "log", opts.color)
    local oid = head_or_empty_error(git_dir)
    local shown = 0
    while oid and oid ~= "" and shown < opts.limit do
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "commit" then break end
        local commit = Objects.parse_commit(content)
        local subject = commit.message:match("([^\n]+)") or ""
        if opts.format then
            print(format_log_line(opts.format, oid, subject))
        elseif opts.oneline then
            Color.print(use_color, "commit", oid:sub(1, 7) .. " " .. subject)
        else
            Color.print(use_color, "commit", "commit " .. oid)
            print("    " .. subject)
            print("")
        end
        oid = commit.parents[1]
        shown = shown + 1
        Progress.maybe(Log)
    end
end

function Log.whatchanged(args, cwd)
    local _, git_dir = Path.require_repo(cwd)
    local opts = parse_log_args(args)
    opts.oneline = true
    local use_color = Color.enabled(git_dir, "log", opts.color)
    local oid = head_or_empty_error(git_dir)
    local shown = 0
    while oid and oid ~= "" and shown < opts.limit do
        local kind, content = Objects.read_loose(git_dir, oid)
        if kind ~= "commit" then break end
        local commit = Objects.parse_commit(content)
        local subject = commit.message:match("([^\n]+)") or ""
        Color.print(use_color, "commit", oid:sub(1, 7) .. " " .. subject)
        local old_index = commit.parents[1] and Tree.commit_index(git_dir, commit.parents[1]) or {}
        local new_index = Tree.to_index(git_dir, commit.tree, "", {})
        local raw_opts = { abbrev = 7 }
        for _, change in ipairs(Diff.index_changes(old_index, new_index)) do
            local old_entry = change.old or { mode = "000000", oid = Refs.zero_oid() }
            local new_entry = change.new or { mode = "000000", oid = Refs.zero_oid() }
            print(string.format(":%s %s %s %s %s\t%s",
                Diff.mode6(old_entry.mode),
                Diff.mode6(new_entry.mode),
                (old_entry.oid or Refs.zero_oid()):sub(1, raw_opts.abbrev),
                (new_entry.oid or Refs.zero_oid()):sub(1, raw_opts.abbrev),
                change.status,
                change.path))
        end
        oid = commit.parents[1]
        shown = shown + 1
        Progress.maybe(Log)
    end
end

function Log.cli(argv, env)
    Log.run(argv, env.cwd)
end

function Log.whatchanged_cli(argv, env)
    Log.whatchanged(argv, env.cwd)
end

return Log
