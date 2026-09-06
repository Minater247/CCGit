local FS = loadModule("lib.fs")
local Util = loadModule("lib.util")
local Objects = loadModule("lib.objects")
local Protocol = loadModule("lib.protocol")
local Decode = loadModule("lib.decode")
local Progress = loadModule("lib.progress")
local Add = loadModule("lib.command.add")
local Apply = loadModule("lib.command.apply")
local Branch = loadModule("lib.command.branch")
local CheckAttr = loadModule("lib.command.check_attr")
local CheckIgnore = loadModule("lib.command.check_ignore")
local CheckMailmap = loadModule("lib.command.check_mailmap")
local Clean = loadModule("lib.command.clean")
local Checkout = loadModule("lib.command.checkout")
local CheckoutIndex = loadModule("lib.command.checkout_index")
local Cherry = loadModule("lib.command.cherry")
local CheckRefFormat = loadModule("lib.command.check_ref_format")
local ConfigCommand = loadModule("lib.command.config")
local ConfigStore = loadModule("lib.config_store")
local CommitTree = loadModule("lib.command.commit_tree")
local CountObjects = loadModule("lib.command.count_objects")
local CherryPick = loadModule("lib.command.cherry_pick")
local Credential = loadModule("lib.credential")
local CatFile = loadModule("lib.command.cat_file")
local Describe = loadModule("lib.command.describe")
local Diff = loadModule("lib.command.diff")
local Fetch = loadModule("lib.fetch")
local Fsck = loadModule("lib.command.fsck")
local ForEachRef = loadModule("lib.command.for_each_ref")
local Grep = loadModule("lib.command.grep")
local History = loadModule("lib.history")
local HashObject = loadModule("lib.command.hash_object")
local Path = loadModule("lib.path")
local Refs = loadModule("lib.refs")
local Reflog = loadModule("lib.reflog")
local Revision = loadModule("lib.revision")
local Reset = loadModule("lib.command.reset")
local Commit = loadModule("lib.command.commit")
local Mv = loadModule("lib.command.mv")
local LsRemote = loadModule("lib.command.ls_remote")
local Merge = loadModule("lib.command.merge")
local MergeBase = loadModule("lib.command.merge_base")
local MergeFile = loadModule("lib.command.merge_file")
local MkTree = loadModule("lib.command.mktree")
local MkTag = loadModule("lib.command.mktag")
local NameRev = loadModule("lib.command.name_rev")
local Notes = loadModule("lib.command.notes")
local PackRefs = loadModule("lib.command.pack_refs")
local Prune = loadModule("lib.command.prune")
local Remote = loadModule("lib.command.remote")
local Rebase = loadModule("lib.command.rebase")
local Replace = loadModule("lib.command.replace")
local ReadTree = loadModule("lib.command.read_tree")
local Revert = loadModule("lib.command.revert")
local Restore = loadModule("lib.command.restore")
local Rm = loadModule("lib.command.rm")
local ShowRef = loadModule("lib.command.show_ref")
local Show = loadModule("lib.command.show")
local ShowBranch = loadModule("lib.command.show_branch")
local Shortlog = loadModule("lib.command.shortlog")
local Stash = loadModule("lib.command.stash")
local Status = loadModule("lib.command.status")
local SymbolicRef = loadModule("lib.command.symbolic_ref")
local Tag = loadModule("lib.command.tag")
local InterpretTrailers = loadModule("lib.command.interpret_trailers")
local Log = loadModule("lib.command.log")
local LsFiles = loadModule("lib.command.ls_files")
local Stripspace = loadModule("lib.command.stripspace")
local LsTree = loadModule("lib.command.ls_tree")
local RevParse = loadModule("lib.command.rev_parse")
local RevList = loadModule("lib.command.rev_list")
local Var = loadModule("lib.command.var")
local VerifyCommit = loadModule("lib.command.verify_commit")
local VerifyTag = loadModule("lib.command.verify_tag")
local Tree = loadModule("lib.tree")
local UpdateIndex = loadModule("lib.command.update_index")
local UpdateRef = loadModule("lib.command.update_ref")
local UpdateServerInfo = loadModule("lib.command.update_server_info")
local UnpackFile = loadModule("lib.command.unpack_file")
local URL = loadModule("lib.url")
local WriteTree = loadModule("lib.command.write_tree")
local Scope = loadModule("lib.scope")

local Repo = {}
Scope.Repo = Repo
Scope.FS = FS
Scope.Util = Util
Scope.Objects = Objects
Scope.Protocol = Protocol
Scope.Decode = Decode
Scope.Progress = Progress
Scope.Credential = Credential

local repo_name_from_url = URL.repo_name
local normalize_clone_url = URL.normalize_clone
local resolve_local_path = Path.resolve_local
local resolve_from = Path.resolve_from
local relpath = Path.relpath
local find_repo = Path.require_repo
local read_packed_refs = Refs.read_packed
local read_ref = Refs.read
local head_ref = Refs.head_ref
local head_oid = Refs.head_oid
local zero_oid = Refs.zero_oid
local append_reflog = Refs.append_reflog
local write_ref = Refs.write
local update_head = Refs.update_head
local current_branch = Refs.current_branch
local collect_refs = Refs.collect
local resolve_rev = Revision.resolve
local resolve_object = Revision.resolve_object
local resolve_tree = Revision.resolve_tree
local mode_for_listing = Tree.mode_for_listing
local list_tree_entries = Tree.list_entries
local tree_to_index = Tree.to_index
local commit_tree_index = Tree.commit_index
local index_equals = Tree.index_equals
local write_index_to_worktree = Tree.write_index_to_worktree
local tree_from_index = Tree.from_index
local tree_lookup = Tree.lookup
local is_ancestor = History.is_ancestor
local merge_base_oid = History.merge_base
local branch_config_set = ConfigStore.branch_set
local branch_config_get = ConfigStore.branch_get
local write_config = ConfigStore.write_default
local read_config = ConfigStore.read
local remote_url = ConfigStore.remote_url

local function fetch_pack(url, opts, git_dir)
    opts.version = opts.version or Repo.version
    return Fetch.fetch_pack(url, opts, git_dir)
end

function Repo.init_repo(repo)
    local git_dir = Objects.repo_git_dir(repo)
    local existed = FS.exists(git_dir)
    FS.ensure_dir(repo)
    FS.ensure_dir(FS.path_join(git_dir, "objects"))
    FS.ensure_dir(FS.path_join(git_dir, "refs", "heads"))
    FS.ensure_dir(FS.path_join(git_dir, "refs", "tags"))
    if not FS.exists(FS.path_join(git_dir, "HEAD")) then
        FS.write_file(FS.path_join(git_dir, "HEAD"), "ref: refs/heads/main\n")
    end
    return git_dir, existed
end

local function merge_headers(base, extra)
    local out = {}
    for k, v in pairs(base) do
        out[k] = v
    end
    for k, v in pairs(extra) do
        out[k] = v
    end
    return out
end

local function clone_submodules(repo, parent_url, commit_oid, opts)
    local modules_path = FS.path_join(repo, ".gitmodules")
    if not FS.exists(modules_path) then return end
    local modules = {}
    for _, entry in ipairs(ConfigStore.parse_entries(FS.read_file(modules_path))) do
        local name = entry.section and entry.section:match("^submodule%.(.+)$")
        if name then
            modules[name] = modules[name] or {}
            modules[name][entry.leaf] = entry.value
        end
    end
    local index = Objects.commit_index(Objects.repo_git_dir(repo), commit_oid)
    local paths = {}
    for path, entry in pairs(index) do
        if entry.mode == "160000" then paths[#paths + 1] = path end
    end
    table.sort(paths)
    for _, path in ipairs(paths) do
        local module
        for _, candidate in pairs(modules) do
            if candidate.path == path then module = candidate break end
        end
        if not module or not module.url then
            error("No url found for submodule path '" .. path .. "' in .gitmodules")
        end
        Repo.clone(URL.resolve_submodule(parent_url, module.url), Path.resolve_inside(repo, path), {
            checkout_oid = index[path].oid,
            quiet = opts.quiet,
            recurse_submodules = true,
            transport = opts.transport,
        })
    end
end

function Repo.clone(url, dest, opts)
    opts = opts or {}
    url = normalize_clone_url(url)
    local remote_name = opts.origin or "origin"
    if not Refs.valid_name("refs/remotes/" .. remote_name .. "/x") then
        error("fatal: '" .. remote_name .. "' is not a valid remote name", 0)
    end
    for _, parameter in ipairs(opts.config or {}) do
        ConfigStore.parse_parameter(parameter)
    end
    local clean_url, auth_headers = Credential.auth_for_url(url)
    dest = resolve_local_path(dest or repo_name_from_url(url))
    if FS.exists(dest) and #FS.list(dest) > 0 then
        error("destination path already exists and is not empty: " .. dest)
    end

    local progress = opts.progress or Progress.new({ quiet = opts.quiet or opts.progress_enabled == false })
    progress:line("Cloning into '" .. dest .. "'...")

    local transport = opts.transport or Protocol.default_transport()
    local base = clean_url:gsub("/+$", "")
    local info = transport.get(base .. "/info/refs?service=git-upload-pack", merge_headers(auth_headers, {
        ["Git-Protocol"] = "version=1",
    }))
    Progress.maybe(progress)
    local refs, advertised_head = Protocol.parse_info_refs(info)
    local selected_ref
    local selected_oid
    if opts.branch then
        selected_ref = "refs/heads/" .. opts.branch
        selected_oid = refs[selected_ref]
        if not selected_oid then
            selected_ref = "refs/tags/" .. opts.branch
            selected_oid = refs[selected_ref]
        end
        if not selected_oid then
            error("remote branch '" .. opts.branch .. "' not found")
        end
    else
        selected_ref = advertised_head or "refs/heads/main"
        selected_oid = refs[selected_ref] or refs.HEAD
        if not selected_oid then
            for ref, oid in pairs(refs) do
                if ref:match("^refs/heads/") then
                    selected_ref, selected_oid = ref, oid
                    break
                end
            end
        end
    end
    if not selected_oid then
        error("remote did not advertise a cloneable branch")
    end

    local want_oids = { selected_oid }
    local seen_wants = { [selected_oid] = true }
    for ref, oid in pairs(refs) do
        if (ref:match("^refs/heads/") or ref:match("^refs/tags/")) and not seen_wants[oid] then
            want_oids[#want_oids + 1] = oid
            seen_wants[oid] = true
        end
    end

    local wants = {}
    wants[#wants + 1] = Protocol.pkt_line("want " .. want_oids[1] .. " side-band-64k ofs-delta agent=ccgit/" .. Repo.version .. "\n")
    for i = 2, #want_oids do
        wants[#wants + 1] = Protocol.pkt_line("want " .. want_oids[i] .. "\n")
    end
    wants[#wants + 1] = Protocol.pkt_flush()
    wants[#wants + 1] = Protocol.pkt_line("done\n")

    local response = transport.post(base .. "/git-upload-pack", table.concat(wants), merge_headers(auth_headers, {
        ["Content-Type"] = "application/x-git-upload-pack-request",
        ["Accept"] = "application/x-git-upload-pack-result",
    }))
    local pack = Protocol.parse_sideband(response, progress)
    local entries = Decode.index_pack(pack, progress, { keep_content = true })
    local decoded_objects = {}
    for _, entry in ipairs(entries) do
        if entry.content then
            decoded_objects[entry.oid] = { kind = entry.kind, content = entry.content }
        end
    end


    local checkout_oid = opts.checkout_oid or selected_oid
    if not decoded_objects[checkout_oid] then
        error("remote did not send required commit " .. checkout_oid)
    end
    local peeled = {}
    while true do
        if peeled[checkout_oid] then
            error("tag cycle while resolving " .. selected_ref)
        end
        peeled[checkout_oid] = true
        local object = decoded_objects[checkout_oid]
        if not object or object.kind ~= "tag" then
            break
        end
        checkout_oid = Objects.parse_tag(object.content).object
    end

    local git_dir = Repo.init_repo(dest)
    write_config(git_dir, clean_url, remote_name, opts.config)
    Objects.write_pack(git_dir, pack, entries, progress)
    Objects.assert_checkout_safe(dest, checkout_oid)
    local branch_name = not opts.checkout_oid and selected_ref:match("^refs/heads/(.+)$") or nil
    Objects.checkout_commit(dest, checkout_oid, progress, { prechecked = true, objects = decoded_objects })
    if branch_name then
        FS.write_file(FS.path_join(git_dir, "HEAD"), "ref: refs/heads/" .. branch_name .. "\n")
    else
        FS.write_file(FS.path_join(git_dir, "HEAD"), checkout_oid .. "\n")
    end
    for ref, oid in pairs(refs) do
        if ref:match("^refs/heads/") then
            write_ref(git_dir, "refs/remotes/" .. remote_name .. "/" .. ref:match("^refs/heads/(.+)$"), oid, "clone: from " .. clean_url)
        elseif ref:match("^refs/tags/") and not ref:match("%^{}$") then
            write_ref(git_dir, ref, oid, "clone: from " .. clean_url)
        end
        Progress.maybe(progress)
    end
    if branch_name then
        write_ref(git_dir, "refs/heads/" .. branch_name, checkout_oid, "clone: from " .. clean_url)
        branch_config_set(git_dir, branch_name, "remote", remote_name)
        branch_config_set(git_dir, branch_name, "merge", "refs/heads/" .. branch_name)
    end
    if advertised_head and refs[advertised_head] then
        local remote_head = "refs/remotes/" .. remote_name .. "/" .. advertised_head:match("^refs/heads/(.+)$")
        FS.write_file(FS.path_join(git_dir, "refs", "remotes", remote_name, "HEAD"), "ref: " .. remote_head .. "\n")
    end
    append_reflog(git_dir, "HEAD", zero_oid(), checkout_oid, "clone: from " .. clean_url)
    if opts.recurse_submodules then
        clone_submodules(dest, clean_url, checkout_oid, opts)
    end
    return { path = dest, head = checkout_oid, branch = branch_name, objects = #entries }
end

function Repo.init(path, opts)
    opts = opts or {}
    path = resolve_local_path(path or ".")
    local git_dir = opts.bare and path or FS.path_join(path, ".git")
    local existed = FS.exists(FS.path_join(git_dir, "HEAD"))
    FS.ensure_dir(path)
    FS.ensure_dir(FS.path_join(git_dir, "objects"))
    FS.ensure_dir(FS.path_join(git_dir, "refs", "heads"))
    FS.ensure_dir(FS.path_join(git_dir, "refs", "tags"))
    if not existed then
        FS.write_file(FS.path_join(git_dir, "HEAD"), "ref: refs/heads/" .. (opts.initial_branch or "main") .. "\n")
    end
    if opts.bare and not existed then
        ConfigStore.set_path(FS.path_join(git_dir, "config"), "core.bare", "true", {})
    end
    if opts.shared and not existed then
        ConfigStore.set_path(FS.path_join(git_dir, "config"), "core.sharedRepository", opts.shared, {})
    end
    if not opts.quiet then
        local where = opts.bare and (git_dir .. "/") or (FS.path_join(path, ".git") .. "/")
        print((existed and "Reinitialized existing" or "Initialized empty") .. " Git repository in " .. where)
    end
    return git_dir
end

function Repo.init_db(path, opts)
    Repo.init(path, opts)
end

Repo.ls_remote = LsRemote.run
Repo.remote = Remote.run

function Repo.fetch(args, cwd, opts)
    local repo, git_dir = find_repo(cwd)
    local remote_name = "origin"
    local url
    if args[1] then
        if args[1]:match("^https?://") or args[1]:match("^[%w.-]+%.[%w-]+/.+") then
            url = args[1]
        elseif args[1]:sub(1, 1) ~= "-" then
            remote_name = args[1]
        end
    end
    url = url or remote_url(git_dir, remote_name)
    if not url then
        error("No such remote: " .. remote_name)
    end
    local refs, entries, pack, normalized_url = fetch_pack(url, opts, git_dir)
    if not opts.quiet then
        print("From " .. normalized_url)
    end
    if #pack > 0 then
        Objects.write_pack(git_dir, pack, entries, opts.progress)
    end
    for ref, oid in pairs(refs) do
        if ref:match("^refs/heads/") then
            local branch = ref:match("^refs/heads/(.+)$")
            local remote_ref = "refs/remotes/" .. remote_name .. "/" .. branch
            local old_oid = read_ref(git_dir, remote_ref)
            write_ref(git_dir, remote_ref, oid, "fetch " .. remote_name)
            if not opts.quiet then
                if not old_oid then
                    print(" * [new branch]      " .. branch .. " -> " .. remote_name .. "/" .. branch)
                elseif old_oid ~= oid then
                    print("   " .. old_oid:sub(1, 7) .. ".." .. oid:sub(1, 7) .. "  " .. branch .. " -> " .. remote_name .. "/" .. branch)
                end
            end
        elseif ref:match("^refs/tags/") and not ref:match("%^{}$") then
            write_ref(git_dir, ref, oid, "fetch " .. remote_name)
        end
    end
    return refs
end

function Repo.pull(args, cwd, opts)
    local repo, git_dir = find_repo(cwd)
    local branch = current_branch(git_dir)
    if not branch then
        error("cannot pull while HEAD is detached")
    end
    Repo.fetch(args, cwd, opts)
    local remote_name = args[1] and args[1]:sub(1, 1) ~= "-" and args[1] or "origin"
    local oid = read_ref(git_dir, "refs/remotes/" .. remote_name .. "/" .. branch)
    if not oid then
        error("no remote ref for " .. remote_name .. "/" .. branch)
    end
    local head = read_ref(git_dir, "refs/heads/" .. branch) or head_oid(git_dir)
    if head and head ~= "" then
        if head == oid or History.is_ancestor(git_dir, oid, head) then
            print("Already up to date.")
            return
        end
        if not History.is_ancestor(git_dir, head, oid) then
            error("hint: You have divergent branches and need to specify how to reconcile them.\n" ..
                "fatal: Need to specify how to reconcile divergent branches.", 0)
        end
    end
    Objects.assert_checkout_safe(repo, oid)
    Objects.checkout_commit(repo, oid, nil, { prechecked = true })
    update_head(git_dir, oid, "pull " .. remote_name .. ": Fast-forward")
    print("Fast-forward")
end

Repo.add = Add.run
Repo.commit = Commit.run

Repo.branch = Branch.run

Repo.checkout = Checkout.run

Repo.reset = Reset.run

Repo.status = Status.run

Repo.apply = Apply.run

Repo.diff = Diff.run
Repo.diff_tree = Diff.tree
Repo.diff_index = Diff.index
Repo.diff_files = Diff.files

local index_changes = Diff.index_changes
local mode6 = Diff.mode6

Repo.log = Log.run
Repo.whatchanged = Log.whatchanged

Repo.rev_parse = RevParse.run
Repo.cat_file = CatFile.run
Repo.ls_tree = LsTree.run
Repo.ls_files = LsFiles.run
Repo.hash_object = HashObject.run
Repo.update_index = UpdateIndex.run
Repo.read_tree = ReadTree.run
Repo.checkout_index = CheckoutIndex.run
Repo.write_tree = WriteTree.run
Repo.mktree = MkTree.run
Repo.mktag = MkTag.run

Repo.check_ignore = CheckIgnore.run
Repo.check_attr = CheckAttr.run
Repo.stripspace = Stripspace.run
Repo.interpret_trailers = InterpretTrailers.run

Repo.var = Var.run

Scope.find_repo = find_repo
Scope.resolve_from = resolve_from
Scope.resolve_rev = resolve_rev
Scope.read_config = read_config
Scope.remote_url = remote_url
Scope.current_branch = current_branch
Scope.read_ref = read_ref
Scope.zero_oid = zero_oid
Scope.is_ancestor = is_ancestor
Scope.branch_config_set = branch_config_set
Scope.branch_config_get = branch_config_get

loadModule("lib.format", { immediate = true })
loadModule("lib.mail", { immediate = true })
loadModule("lib.pack", { immediate = true })
loadModule("lib.send_pack", { immediate = true })

Repo.commit_tree = CommitTree.run
Repo.update_ref = UpdateRef.run
Repo.symbolic_ref = SymbolicRef.run
Repo.for_each_ref = ForEachRef.run
Repo.tag = Tag.run
Repo.rev_list = RevList.run

Repo.check_mailmap = CheckMailmap.run
Repo.notes = Notes.run
Repo.replace = Replace.run
Repo.pack_refs = PackRefs.run
Repo.update_server_info = UpdateServerInfo.run

Repo.name_rev = NameRev.run
Repo.show_branch = ShowBranch.run

Repo.unpack_file = UnpackFile.run
Repo.cherry = Cherry.run

Repo.merge_file = MergeFile.run

Repo.shortlog = Shortlog.run
Repo.show = Show.run
Repo.grep = Grep.run

Repo.rm = Rm.run
Repo.mv = Mv.run
Repo.restore = Restore.run
Repo.clean = Clean.run

Repo.count_objects = CountObjects.run

Repo.merge_base = MergeBase.run

Repo.merge = Merge.run
Repo.cherry_pick = CherryPick.run
Repo.revert = Revert.run
Repo.stash = Stash.run
Repo.rebase = Rebase.run

Repo.describe = Describe.run

Scope.resolve_object = resolve_object
Scope.resolve_tree = resolve_tree
Scope.list_tree_entries = list_tree_entries
loadModule("lib.tar", { immediate = true })

Repo.config = ConfigCommand.run

Repo.reflog = Reflog.run

Repo.check_ref_format = CheckRefFormat.run
Repo.fsck = Fsck.run
Repo.verify_commit = VerifyCommit.run
Repo.verify_tag = VerifyTag.run
Repo.prune = Prune.run
Repo.show_ref = ShowRef.run

Repo._private = {
    find_repo = find_repo,
    resolve_rev = resolve_rev,
    head_oid = head_oid,
}

return Repo
