local Scope = loadModule("lib.scope")
local Credential = loadModule("lib.credential")
local Sha1 = loadModule("lib.sha1")
local Zlib = loadModule("lib.zlib")

local function pack32(n)
    n = n or 0
    return string.char(
        math.floor(n / 16777216) % 256,
        math.floor(n / 65536) % 256,
        math.floor(n / 256) % 256,
        n % 256
    )
end

local function pack_object_header(kind_num, size)
    local first = kind_num * 16 + (size % 16)
    size = math.floor(size / 16)
    local out = {}
    if size > 0 then
        first = first + 128
    end
    out[#out + 1] = string.char(first)
    while size > 0 do
        local b = size % 128
        size = math.floor(size / 128)
        if size > 0 then
            b = b + 128
        end
        out[#out + 1] = string.char(b)
    end
    return table.concat(out)
end

local Repo = Scope.Repo
local FS = Scope.FS
local Util = Scope.Util
local Objects = Scope.Objects
local Protocol = Scope.Protocol
local Progress = Scope.Progress
local find_repo = Scope.find_repo
local remote_url = Scope.remote_url
local current_branch = Scope.current_branch
local zero_oid = Scope.zero_oid
local resolve_rev = Scope.resolve_rev
local is_ancestor = Scope.is_ancestor
local branch_config_set = Scope.branch_config_set
local branch_config_get = Scope.branch_config_get

    local type_nums = {
        commit = 1,
        tree = 2,
        blob = 3,
        tag = 4,
    }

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

    local function normalize_ref(name)
        if name:match("^refs/") then
            return name
        end
        return "refs/heads/" .. name
    end

    local function collect_reachable(git_dir, oid, stop, out, seen)
        if not oid or oid == "" or oid == zero_oid() or stop[oid] or seen[oid] then
            return
        end
        local kind, content = Objects.read_loose(git_dir, oid)
        seen[oid] = true
        out[#out + 1] = { oid = oid, kind = kind, content = content }
        if kind == "commit" then
            local commit = Objects.parse_commit(content)
            collect_reachable(git_dir, commit.tree, stop, out, seen)
            for _, parent in ipairs(commit.parents) do
                collect_reachable(git_dir, parent, stop, out, seen)
            end
        elseif kind == "tree" then
            for _, entry in ipairs(Objects.parse_tree(content)) do
                collect_reachable(git_dir, entry.oid, stop, out, seen)
            end
        elseif kind == "tag" then
            collect_reachable(git_dir, content:match("^object (%x+)"), stop, out, seen)
        end
        Progress.maybe(Repo)
    end

    local function mark_remote_reachable(git_dir, oid, stop, seen)
        if not oid or oid == "" or oid == zero_oid() or seen[oid] then
            return
        end
        local ok, kind, content = pcall(Objects.read_loose, git_dir, oid)
        if not ok then
            return
        end
        seen[oid] = true
        stop[oid] = true
        if kind == "commit" then
            local commit = Objects.parse_commit(content)
            mark_remote_reachable(git_dir, commit.tree, stop, seen)
            for _, parent in ipairs(commit.parents) do
                mark_remote_reachable(git_dir, parent, stop, seen)
            end
        elseif kind == "tree" then
            for _, entry in ipairs(Objects.parse_tree(content)) do
                mark_remote_reachable(git_dir, entry.oid, stop, seen)
            end
        elseif kind == "tag" then
            mark_remote_reachable(git_dir, content:match("^object (%x+)"), stop, seen)
        end
        Progress.maybe(Repo)
    end

    local function advertised_reachable_set(git_dir, refs)
        local stop = {}
        local seen = {}
        for _, oid in pairs(refs) do
            mark_remote_reachable(git_dir, oid, stop, seen)
        end
        return stop
    end

    local function build_pack(objects)
        local parts = { "PACK", pack32(2), pack32(#objects) }
        for _, obj in ipairs(objects) do
            local type_num = type_nums[obj.kind]
            if not type_num then
                error("cannot pack object type " .. tostring(obj.kind))
            end
            parts[#parts + 1] = pack_object_header(type_num, #obj.content)
            parts[#parts + 1] = Zlib.store(obj.content)
            Progress.maybe(Repo)
        end
        local body = table.concat(parts)
        return body .. Sha1.binary(body)
    end

    local function append_status_lines(lines, data)
        if data:match("^%x%x%x%x") then
            local nested = Protocol.parse_pkt_lines(data)
            local consumed = false
            for _, payload in ipairs(nested) do
                if payload then
                    consumed = true
                    append_status_lines(lines, payload)
                end
            end
            if consumed then
                return
            end
        end
        for _, line in ipairs(Util.split_lines(data)) do
            if line ~= "" then
                lines[#lines + 1] = line
            end
        end
    end

    local function parse_receive_status(response, progress)
        local lines = {}
        for _, payload in ipairs(Protocol.parse_pkt_lines(response)) do
            if payload and #payload > 0 then
                local channel = Util.byte(payload, 1)
                local data
                if channel == 1 or channel == 2 or channel == 3 then
                    data = payload:sub(2)
                    if channel == 2 and progress then
                        progress:remote(data)
                    elseif channel == 3 then
                        error(Util.trim_newline(data))
                    end
                else
                    data = payload
                end
                if data then
                    append_status_lines(lines, data)
                end
            end
        end
        local ok = false
        for _, line in ipairs(lines) do
            if line:match("^unpack ok") then
                ok = true
            end
            local ref, reason = line:match("^ng ([^ ]+) (.+)$")
            if ref then
                error("remote rejected " .. ref .. ": " .. reason)
            end
            if line:match("^ok ") then
                ok = true
            end
        end
        if not ok then
            error("remote did not report successful push")
        end
    end

    local function upstream_error(branch)
        error("fatal: The current branch " .. branch .. " has no upstream branch.\n" ..
            "To push the current branch and set the remote as upstream, use\n\n" ..
            "    git push --set-upstream origin " .. branch .. "\n\n" ..
            "To have this happen automatically for branches without a tracking\n" ..
            "upstream, see 'push.autoSetupRemote' in 'git help config'.\n", 0)
    end

    local function resolve_push_args(args, git_dir)
        local remote_name = "origin"
        local force = false
        local set_upstream = false
        local delete = false
        local values = {}
        local i = 1
        while i <= #args do
            local arg = args[i]
            if arg == "-f" or arg == "--force" then
                force = true
            elseif arg == "-u" or arg == "--set-upstream" then
                set_upstream = true
            elseif arg == "-d" or arg == "--delete" then
                delete = true
            elseif arg == "--repo" then
                remote_name = args[i + 1]
                i = i + 1
            elseif arg:match("^%-%-repo=") then
                remote_name = arg:match("=(.+)$")
            elseif arg:sub(1, 1) == "-" then
                error("unsupported push option: " .. arg)
            else
                values[#values + 1] = arg
            end
            i = i + 1
        end
        if values[1] then
            remote_name = values[1]
        end
        local branch = current_branch(git_dir)
        if not branch and not values[2] then
            error("fatal: You are not currently on a branch.")
        end
        local explicit_refspec = values[2] ~= nil
        local refspec
        if explicit_refspec then
            refspec = values[2]
        else
            local upstream_remote = branch_config_get(git_dir, branch, "remote")
            local upstream_merge = branch_config_get(git_dir, branch, "merge")
            if not upstream_remote or not upstream_merge then
                upstream_error(branch)
            end
            if values[1] and values[1] ~= upstream_remote then
                error("fatal: The upstream branch of your current branch does not match\n" ..
                    "the name of your current branch.  To push to the upstream branch\n" ..
                    "on the remote, use\n\n" ..
                    "    git push " .. values[1] .. " HEAD:" .. upstream_merge .. "\n\n" ..
                    "To push to the branch of the same name on the remote, use\n\n" ..
                    "    git push " .. values[1] .. " HEAD\n", 0)
            end
            remote_name = values[1] or upstream_remote
            refspec = branch .. ":" .. upstream_merge
        end
        local src, dst = refspec:match("^([^:]*):(.*)$")
        if not src then
            src = delete and "" or refspec
            dst = refspec
        end
        if dst == "" then
            dst = src
        end
        if delete then
            src = ""
        end
        return {
            remote_name = remote_name,
            force = force,
            set_upstream = set_upstream,
            src = src,
            dst = normalize_ref(dst),
            branch = branch,
            explicit_refspec = explicit_refspec,
        }
    end

    local function remote_tracking_ref(remote_name, dst)
        local branch = dst:match("^refs/heads/(.+)$")
        if not branch or remote_name:match("^https?://") then
            return nil
        end
        return "refs/remotes/" .. remote_name .. "/" .. branch
    end

    local function update_remote_tracking_ref(git_dir, spec, oid)
        local ref = remote_tracking_ref(spec.remote_name, spec.dst)
        if not ref then
            return
        end
        local path = FS.path_join(git_dir, ref)
        if oid == zero_oid() then
            if FS.exists(path) then
                FS.delete(path)
            end
        else
            FS.write_file(path, oid .. "\n")
        end
    end

    function Repo.push(args, cwd, opts)
        local _, git_dir = find_repo(cwd)
        local spec = resolve_push_args(args, git_dir)
        local url = remote_url(git_dir, spec.remote_name)
        if not url and spec.remote_name:match("^https?://") then
            url = spec.remote_name
        end
        if not url then
            error("No such remote: " .. spec.remote_name)
        end
        local clean_url, auth_headers = Credential.auth_for_url(url)
        local new_oid = zero_oid()
        if spec.src ~= "" then
            local ok_new
            ok_new, new_oid = pcall(resolve_rev, git_dir, spec.src)
            if not ok_new or not new_oid then
                local display_url = clean_url:gsub("/+$", "")
                error("error: src refspec " .. spec.src .. " does not match any\n" ..
                    "error: failed to push some refs to '" .. display_url .. "'", 0)
            end
        end
        local base = clean_url:gsub("/+$", "")
        local transport = opts.transport or Protocol.default_transport()
        local progress = opts.progress or Progress.new({ quiet = opts.quiet })
        local info = transport.get(base .. "/info/refs?service=git-receive-pack", merge_headers(auth_headers, {
            ["Git-Protocol"] = "version=1",
        }))
        local refs = Protocol.parse_info_refs(info)
        local old_oid = refs[spec.dst] or zero_oid()
        if old_oid == new_oid then
            update_remote_tracking_ref(git_dir, spec, new_oid)
            if not opts.quiet then
                print("Everything up-to-date")
            end
            return { old = old_oid, new = new_oid, ref = spec.dst }
        end
        if not spec.force and old_oid ~= zero_oid() then
            local ok, ancestor = pcall(is_ancestor, git_dir, old_oid, new_oid)
            if ok and not ancestor then
                error("fatal: Updates were rejected because the remote contains work that you do not have locally.", 0)
            end
        end
        local objects = {}
        if new_oid ~= zero_oid() then
            local stop = advertised_reachable_set(git_dir, refs)
            stop[old_oid] = true
            collect_reachable(git_dir, new_oid, stop, objects, {})
        end
        if #objects > 0 then
            progress:line("Enumerating objects: " .. tostring(#objects) .. ", done.")
        end
        local command = old_oid .. " " .. new_oid .. " " .. spec.dst .. "\0report-status side-band-64k agent=ccgit/" .. Repo.version .. "\n"
        local request = Protocol.pkt_line(command) .. Protocol.pkt_flush()
        if #objects > 0 then
            local pack = build_pack(objects)
            progress:status(string.format("Writing objects: 100%% (%d/%d), %.2f KiB", #objects, #objects, #pack / 1024), true)
            request = request .. pack
        end
        progress:line("Pushing to " .. clean_url)
        local response = transport.post(base .. "/git-receive-pack", request, merge_headers(auth_headers, {
            ["Content-Type"] = "application/x-git-receive-pack-request",
            ["Accept"] = "application/x-git-receive-pack-result",
        }))
        parse_receive_status(response, progress)
        if spec.set_upstream and spec.branch and spec.dst:match("^refs/heads/") then
            branch_config_set(git_dir, spec.branch, "remote", spec.remote_name)
            branch_config_set(git_dir, spec.branch, "merge", spec.dst)
        end
        update_remote_tracking_ref(git_dir, spec, new_oid)
        if not opts.quiet then
            print("To " .. clean_url)
            local branch = spec.dst:match("^refs/heads/(.+)$") or spec.dst
            if old_oid == zero_oid() then
                print(" * [new branch]      " .. (spec.src ~= "" and spec.src or branch) .. " -> " .. branch)
            elseif new_oid == zero_oid() then
                print(" - [deleted]         " .. branch)
            else
                print("   " .. old_oid:sub(1, 7) .. ".." .. new_oid:sub(1, 7) .. "  " .. (spec.src ~= "" and spec.src or branch) .. " -> " .. branch)
            end
        end
        return { old = old_oid, new = new_oid, ref = spec.dst, objects = #objects }
    end

    function Repo.credential(args)
        Credential.command(args)
    end

return true
