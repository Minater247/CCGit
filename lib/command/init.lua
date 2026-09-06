local Repo = loadModule("lib.repo")
local Args = loadModule("lib.args")

local Command = {}

local function cwd_argv(method)
    return function(argv, env)
        Repo[method](argv, env.cwd, {})
    end
end

local function argv_only(method)
    return function(argv)
        Repo[method](argv)
    end
end

local function clone_options(argv)
    local parsed = Args.parse(argv, {
        options = {
            filter = "value",
            branch = "value",
            b = "value",
            origin = "value",
            o = "value",
            config = "value",
            c = "value",
            ["recurse-submodules"] = "optional",
        },
    })
    local opts = {}
    for _, occurrence in ipairs(parsed.occurrences) do
        local name = occurrence.name
        if name == "filter" then
            if occurrence.kind == "flag" and occurrence.value == false then
                opts.filter = nil
            elseif occurrence.kind == "option" then
                opts.filter = occurrence.value
            else
                error("unsupported clone option: --filter", 0)
            end
        elseif name == "branch" or name == "b" then
            if occurrence.kind ~= "option" then
                error("unsupported clone option: " .. (name == "b" and "-b" or "--branch"), 0)
            end
            opts.branch = occurrence.value
        elseif name == "origin" or name == "o" then
            if occurrence.kind ~= "option" then
                error("unsupported clone option: " .. (name == "o" and "-o" or "--origin"), 0)
            end
            opts.origin = occurrence.value
        elseif name == "config" or name == "c" then
            if occurrence.kind ~= "option" then
                error("unsupported clone option: " .. (name == "c" and "-c" or "--config"), 0)
            end
            opts.config = opts.config or {}
            opts.config[#opts.config + 1] = occurrence.value
        elseif name == "progress" then
            if occurrence.kind ~= "flag" then
                error("unsupported clone option: --progress=" .. tostring(occurrence.value), 0)
            end
            opts.progress_enabled = occurrence.value ~= false
        elseif name == "recurse-submodules" or name == "recursive" then
            if occurrence.kind ~= "flag" then
                error("unsupported clone option: --" .. name .. "=" .. tostring(occurrence.value), 0)
            end
            opts.recurse_submodules = occurrence.value ~= false
        else
            local prefix = #name == 1 and "-" or "--"
            error("unsupported clone option: " .. prefix .. name, 0)
        end
    end
    local positional = {}
    for _, value in ipairs(parsed.values) do positional[#positional + 1] = value end
    for _, value in ipairs(parsed.passthrough) do positional[#positional + 1] = value end

    if opts.filter == "" then
        error("option '--filter' requires a value", 0)
    end
    if opts.branch == "" then
        error("option '--branch' requires a value", 0)
    end
    if opts.origin == "" then
        error("option '--origin' requires a value", 0)
    end
    if opts.filter and opts.filter ~= "blob:none" then
        error("unsupported clone filter: " .. tostring(opts.filter), 0)
    end
    if not positional[1] then
        error("usage: git clone [--filter=blob:none] [--branch <name>] [--origin <name>] [-c <key=value>] [--recurse-submodules] [--progress] <url> [<directory>]", 0)
    end
    if #positional > 2 then
        error("usage: git clone [--filter=blob:none] [--branch <name>] [--origin <name>] [-c <key=value>] [--recurse-submodules] [--progress] <url> [<directory>]", 0)
    end

    return positional[1], positional[2], opts
end

Command.clone = function(argv)
    local url, dest, opts = clone_options(argv)
    Repo.clone(url, dest, opts)
end

Command.fetch = cwd_argv("fetch")
Command.pull = cwd_argv("pull")
Command.push = cwd_argv("push")
Command["ls-remote"] = loadModule("lib.command.ls_remote").cli
Command.credential = argv_only("credential")
Command.remote = loadModule("lib.command.remote").cli

local function init_options(argv)
    local opts = {}
    local path
    local i = 1
    while i <= #argv do
        local arg = argv[i]
        local inline = arg:match("^%-%-[%w%-]+=(.*)$")
        local flag = inline and arg:match("^(%-%-[%w%-]+)=") or arg
        if flag == "-q" or flag == "--quiet" then
            opts.quiet = true
        elseif flag == "--bare" then
            opts.bare = true
        elseif flag == "-b" or flag == "--initial-branch" then
            if inline then
                opts.initial_branch = inline
            else
                i = i + 1
                opts.initial_branch = argv[i]
            end
        elseif flag == "--shared" then
            opts.shared = inline or "group"
        elseif flag == "--object-format" then
            local format = inline
            if not format then
                i = i + 1
                format = argv[i]
            end
            if format ~= "sha1" then
                error("fatal: unknown object format '" .. tostring(format) .. "'", 0)
            end
        elseif arg:sub(1, 1) ~= "-" then
            path = path or arg
        end
        i = i + 1
    end
    return path or ".", opts
end

Command.init = function(argv)
    Repo.init(init_options(argv))
end

Command["init-db"] = function(argv)
    Repo.init_db(init_options(argv))
end

Command.add = loadModule("lib.command.add").cli
Command.stage = Command.add
Command.commit = loadModule("lib.command.commit").cli
Command.branch = loadModule("lib.command.branch").cli
Command.checkout = loadModule("lib.command.checkout").cli
Command.switch = loadModule("lib.command.switch")
Command.reset = loadModule("lib.command.reset").cli
Command.restore = loadModule("lib.command.restore").cli
Command.rm = loadModule("lib.command.rm").cli
Command.mv = loadModule("lib.command.mv").cli
Command.clean = loadModule("lib.command.clean").cli
Command.status = loadModule("lib.command.status").cli

Command.diff = loadModule("lib.command.diff").cli
Command.apply = loadModule("lib.command.apply").cli
Command.log = loadModule("lib.command.log").cli
Command.whatchanged = loadModule("lib.command.log").whatchanged_cli
Command.show = loadModule("lib.command.show").cli
Command["rev-parse"] = loadModule("lib.command.rev_parse").cli
Command["rev-list"] = loadModule("lib.command.rev_list").cli
Command["show-ref"] = loadModule("lib.command.show_ref").cli
Command.tag = loadModule("lib.command.tag").cli
Command["cat-file"] = loadModule("lib.command.cat_file").cli
Command["ls-tree"] = loadModule("lib.command.ls_tree").cli
Command["ls-files"] = loadModule("lib.command.ls_files").cli
Command["hash-object"] = loadModule("lib.command.hash_object").cli
Command["checkout-index"] = loadModule("lib.command.checkout_index").cli
Command["read-tree"] = loadModule("lib.command.read_tree").cli

Command["write-tree"] = loadModule("lib.command.write_tree").cli

Command.mktree = loadModule("lib.command.mktree").cli
Command.mktag = loadModule("lib.command.mktag").cli
Command["commit-tree"] = loadModule("lib.command.commit_tree").cli
Command["update-index"] = loadModule("lib.command.update_index").cli
Command["diff-tree"] = loadModule("lib.command.diff").tree_cli
Command["diff-index"] = loadModule("lib.command.diff").index_cli
Command["diff-files"] = loadModule("lib.command.diff").files_cli
Command["update-ref"] = loadModule("lib.command.update_ref").cli
Command["symbolic-ref"] = loadModule("lib.command.symbolic_ref").cli
Command["for-each-ref"] = loadModule("lib.command.for_each_ref").cli
Command.grep = loadModule("lib.command.grep").cli
Command["check-ignore"] = loadModule("lib.command.check_ignore").cli
Command["check-attr"] = loadModule("lib.command.check_attr").cli
Command["check-mailmap"] = loadModule("lib.command.check_mailmap").cli
Command.notes = loadModule("lib.command.notes").cli
Command.replace = loadModule("lib.command.replace").cli
Command["name-rev"] = loadModule("lib.command.name_rev").cli
Command["show-branch"] = loadModule("lib.command.show_branch").cli
Command["unpack-file"] = loadModule("lib.command.unpack_file").cli
Command.cherry = loadModule("lib.command.cherry").cli
Command.shortlog = loadModule("lib.command.shortlog").cli
Command["count-objects"] = loadModule("lib.command.count_objects").cli
Command["merge-base"] = loadModule("lib.command.merge_base").cli
Command["merge-file"] = loadModule("lib.command.merge_file").cli
Command.merge = loadModule("lib.command.merge").cli
Command.rebase = loadModule("lib.command.rebase").cli
Command["cherry-pick"] = loadModule("lib.command.cherry_pick").cli
Command.revert = loadModule("lib.command.revert").cli
Command.stash = loadModule("lib.command.stash").cli
Command.describe = loadModule("lib.command.describe").cli
Command.archive = cwd_argv("archive")

Command["get-tar-commit-id"] = function()
    Repo.get_tar_commit_id()
end

Command.config = loadModule("lib.command.config").cli
Command.reflog = loadModule("lib.reflog").cli
Command["check-ref-format"] = loadModule("lib.command.check_ref_format").cli
Command["pack-refs"] = loadModule("lib.command.pack_refs").cli
Command["update-server-info"] = loadModule("lib.command.update_server_info").cli
Command.fsck = loadModule("lib.command.fsck").cli
Command["fsck-objects"] = Command.fsck
Command["verify-commit"] = loadModule("lib.command.verify_commit").cli
Command["verify-tag"] = loadModule("lib.command.verify_tag").cli
Command.prune = loadModule("lib.command.prune").cli
Command.stripspace = loadModule("lib.command.stripspace").cli
Command["interpret-trailers"] = loadModule("lib.command.interpret_trailers").cli
Command.var = loadModule("lib.command.var").cli
Command["fmt-merge-msg"] = cwd_argv("fmt_merge_msg")
Command.column = argv_only("column")
Command.mailsplit = cwd_argv("mailsplit")
Command.mailinfo = cwd_argv("mailinfo")
Command["show-index"] = argv_only("show_index")
Command["verify-pack"] = cwd_argv("verify_pack")
Command["prune-packed"] = cwd_argv("prune_packed")
Command["unpack-objects"] = cwd_argv("unpack_objects")

return Command
