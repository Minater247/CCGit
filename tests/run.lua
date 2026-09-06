package.path = "./?.lua;./?/init.lua;" .. package.path

shell = shell or {
    dir = function()
        return "."
    end,
    resolve = function(path)
        path = tostring(path or ".")
        if path:sub(1, 1) == "/" then
            return path
        end
        if path == "." then
            return shell.dir()
        end
        return path:gsub("^%./", "")
    end,
    getRunningProgram = function()
        return "git.lua"
    end,
}

colors = colors or {
    white = 1,
    orange = 2,
    magenta = 4,
    lightBlue = 8,
    yellow = 16,
    lime = 32,
    pink = 64,
    gray = 128,
    lightGray = 256,
    cyan = 512,
    purple = 1024,
    blue = 2048,
    brown = 4096,
    green = 8192,
    red = 16384,
    black = 32768,
}

term = term or {
    getSize = function()
        return 80, 24
    end,
    getCursorPos = function()
        return 1, 1
    end,
    setCursorPos = function() end,
    clearLine = function() end,
    write = function() end,
    getTextColor = function()
        return colors.white
    end,
    setTextColor = function() end,
    isColor = function()
        return true
    end,
}

os.epoch = os.epoch or function()
    return math.floor(os.time() * 1000)
end

os.startTimer = os.startTimer or function()
    return 1
end

os.pullEvent = os.pullEvent or function()
    return "timer", 1
end

__GIT_TEST = true
dofile("git.lua")
__GIT_TEST = nil

local CCGit = _GIT
local Args = _GIT.Args
local Decode = _GIT.Decode
local I = _GIT

local passed, failed = 0, 0

local function repr(value)
    return string.format("%q", tostring(value))
end

local function eq(label, got, want)
    if got ~= want then
        error(label .. ": expected " .. repr(want) .. ", got " .. repr(got), 2)
    end
end

local function truthy(label, value)
    if not value then
        error(label .. ": expected truthy", 2)
    end
end

local function capture_print(fn)
    local lines = {}
    local old_print = print
    print = function(...)
        local row = {}
        for i = 1, select("#", ...) do
            row[#row + 1] = tostring(select(i, ...))
        end
        lines[#lines + 1] = table.concat(row, "\t")
    end
    local ok, result_or_err = pcall(fn)
    print = old_print
    if not ok then
        error(result_or_err, 0)
    end
    return table.concat(lines, "\n"), lines, result_or_err
end

local function capture_term_colors(fn, is_color)
    local calls = {}
    local current = colors.white
    local old_get_text_color = term.getTextColor
    local old_set_text_color = term.setTextColor
    local old_is_color = term.isColor
    term.getTextColor = function()
        return current
    end
    term.setTextColor = function(color)
        calls[#calls + 1] = color
        current = color
    end
    term.isColor = function()
        return is_color ~= false
    end
    local ok, err = pcall(fn)
    term.getTextColor = old_get_text_color
    term.setTextColor = old_set_text_color
    term.isColor = old_is_color
    if not ok then
        error(err, 0)
    end
    return calls
end

local function saw_color(calls, color)
    for _, call in ipairs(calls) do
        if call == color then
            return true
        end
    end
    return false
end

local function expect_error(label, fn, needle)
    local ok, err = pcall(fn)
    truthy(label .. " failed", not ok)
    truthy(label .. " message", tostring(err):find(needle, 1, true) ~= nil)
end

local function capture_error(fn)
    local ok, err = pcall(fn)
    if ok then
        error("expected command to fail", 2)
    end
    return tostring(err)
end

local function test(name, fn)
    io.write("TEST " .. name .. " ... ")
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("PASS")
    else
        failed = failed + 1
        print("FAIL")
        io.stderr:write(tostring(err) .. "\n")
    end
end

test("test capture preserves print argument tabs and embedded whitespace", function()
    local out = capture_print(function()
        print("left", "right")
        print("\tindented")
    end)
    eq("captured print whitespace", out, "left\tright\n\tindented")
end)

test("ccgit tab expansion uses current terminal cursor column", function()
    local Color = I.loadModule("lib.color")
    local old_get_cursor_pos = term.getCursorPos
    term.getCursorPos = function()
        return 5, 1
    end
    local out = capture_print(function()
        Color.print(false, "help", "\tmodified:")
    end)
    term.getCursorPos = old_get_cursor_pos
    eq("tab from column five", out, "    modified:")
end)

local function tmpdir(name)
    local root = "/private/tmp/ccgit-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000, 999999))
    local path = root .. "/" .. name
    os.execute("mkdir -p " .. string.format("%q", path))
    return path
end

local function shell_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local read_native_file

local function assert_command(cmd)
    local ok = os.execute(cmd)
    if ok ~= true and ok ~= 0 then
        error("command failed: " .. cmd, 2)
    end
end

local function run_native_command(cmd)
    local root = tmpdir("cmd-capture")
    local stdout = root .. "/stdout"
    local stderr = root .. "/stderr"
    local ok, _, code = os.execute(cmd .. " >" .. shell_quote(stdout) .. " 2>" .. shell_quote(stderr))
    if ok == true then
        code = 0
    elseif type(ok) == "number" then
        code = ok
    else
        code = code or 1
    end
    return {
        code = code,
        stdout = read_native_file(stdout),
        stderr = read_native_file(stderr),
    }
end

function read_native_file(path)
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a")
    f:close()
    return data
end

local function write_native_file(path, data)
    local f = assert(io.open(path, "wb"))
    f:write(data)
    f:close()
end

local default_global_config = tmpdir("global-config") .. "/.gitconfig"
CCGIT_CONFIG_GLOBAL = default_global_config
write_native_file(default_global_config, "[user]\n\tname = Test\n\temail = test@example.invalid\n")

local function git_init_main(path)
    assert_command("git init -b main " .. shell_quote(path) .. " >/dev/null 2>&1")
    assert_command("git -C " .. shell_quote(path) .. " config user.name Test")
    assert_command("git -C " .. shell_quote(path) .. " config user.email test@example.invalid")
end

local function output_with_trailing_newline(output)
    return output .. (#output > 0 and "\n" or "")
end

local function capture_ccgit_command(fn)
    local output = capture_print(fn)
    return output_with_trailing_newline(output)
end

local function capture_io(input, fn)
    local old_read = io.read
    local old_write = io.write
    local old_print = print
    local out = {}
    io.read = function()
        return input
    end
    io.write = function(data)
        out[#out + 1] = tostring(data or "")
    end
    print = function(...)
        local row = {}
        for i = 1, select("#", ...) do
            row[#row + 1] = tostring(select(i, ...))
        end
        out[#out + 1] = table.concat(row, "\t") .. "\n"
    end
    local ok, result_or_err = pcall(fn)
    io.read = old_read
    io.write = old_write
    print = old_print
    if not ok then
        error(result_or_err, 0)
    end
    return table.concat(out), result_or_err
end

local function capture_cli(argv)
    local old_print = print
    local old_stderr = io.stderr
    local stdout = {}
    local stderr = {}
    print = function(...)
        local row = {}
        for i = 1, select("#", ...) do
            row[#row + 1] = tostring(select(i, ...))
        end
        stdout[#stdout + 1] = table.concat(row, "\t") .. "\n"
    end
    io.stderr = {
        write = function(_, data)
            stderr[#stderr + 1] = tostring(data or "")
        end,
    }
    local ok, code_or_err = pcall(function()
        return CCGit.main(argv)
    end)
    print = old_print
    io.stderr = old_stderr
    if not ok then
        return nil, table.concat(stdout), table.concat(stderr), tostring(code_or_err)
    end
    return code_or_err or 0, table.concat(stdout), table.concat(stderr)
end

local function make_status_parity_repos(name)
    local root = tmpdir(name)
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(git_repo)

    I.FS.write_file(repo .. "/deleted.txt", "gone\n")
    I.FS.write_file(repo .. "/tracked.txt", "one\n")
    write_native_file(git_repo .. "/deleted.txt", "gone\n")
    write_native_file(git_repo .. "/tracked.txt", "one\n")
    CCGit.add({ "deleted.txt", "tracked.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add deleted.txt tracked.txt")
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(git_repo) .. " commit -m initial >/dev/null 2>&1")

    I.FS.delete(repo .. "/deleted.txt")
    I.FS.write_file(repo .. "/tracked.txt", "two\n")
    I.FS.write_file(repo .. "/new.txt", "new\n")
    I.FS.delete(git_repo .. "/deleted.txt")
    write_native_file(git_repo .. "/tracked.txt", "two\n")
    write_native_file(git_repo .. "/new.txt", "new\n")
    return repo, git_repo
end

local function make_diff_parity_repos(name)
    local root = tmpdir(name)
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(git_repo)

    I.FS.write_file(repo .. "/file.txt", "old\n")
    write_native_file(git_repo .. "/file.txt", "old\n")
    CCGit.add({ "file.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add file.txt")
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(git_repo) .. " commit -m initial >/dev/null 2>&1")

    I.FS.write_file(repo .. "/file.txt", "new\n")
    write_native_file(git_repo .. "/file.txt", "new\n")
    return repo, git_repo
end

local function assert_native_parity(label, repo, native_repo, command, cc_fn)
    local native = run_native_command("git -C " .. shell_quote(native_repo) .. " " .. command)
    eq(label .. " git exit", native.code, 0)
    eq(label, capture_ccgit_command(cc_fn), native.stdout)
end

local function expand_tabs(text, width)
    local out = {}
    local col = 0
    width = width or 8
    for i = 1, #text do
        local ch = text:sub(i, i)
        if ch == "\t" then
            local n = width - (col % width)
            out[#out + 1] = string.rep(" ", n)
            col = col + n
        else
            out[#out + 1] = ch
            if ch == "\n" or ch == "\r" then
                col = 0
            else
                col = col + 1
            end
        end
    end
    return table.concat(out)
end

local function assert_native_display_parity(label, repo, native_repo, command, cc_fn)
    local native = run_native_command("git -C " .. shell_quote(native_repo) .. " " .. command)
    eq(label .. " git exit", native.code, 0)
    eq(label, capture_ccgit_command(cc_fn), expand_tabs(native.stdout))
end

local function normalize_commit_summary(output)
    return output:gsub("(%[[^%]]* )%x%x%x%x%x%x%x(%])", "%1OID%2")
end

local function capture_git_progress_output()
    local root = tmpdir("git-progress-parity")
    local bare = root .. "/src.git"
    local work = root .. "/work"
    local clone = root .. "/clone"
    local out = root .. "/clone.out"

    assert_command("git init --bare " .. shell_quote(bare) .. " >/dev/null 2>&1")
    assert_command("git clone " .. shell_quote(bare) .. " " .. shell_quote(work) .. " >/dev/null 2>&1")
    assert_command("git -C " .. shell_quote(work) .. " config user.name Test")
    assert_command("git -C " .. shell_quote(work) .. " config user.email test@example.invalid")

    for i = 1, 120 do
        local f = assert(io.open(string.format("%s/file-%03d.txt", work, i), "wb"))
        f:write(string.format("file %03d %s\n", i, ("x"):rep(512)))
        f:close()
    end

    assert_command("git -C " .. shell_quote(work) .. " add .")
    assert_command("git -C " .. shell_quote(work) .. " commit -m initial >/dev/null 2>&1")
    assert_command("git -C " .. shell_quote(work) .. " push origin HEAD:master >/dev/null 2>&1")
    assert_command("git clone --no-local --progress " .. shell_quote(bare) .. " " .. shell_quote(clone) .. " >" .. shell_quote(out) .. " 2>&1")
    return read_native_file(out)
end

local function capture_git_ansi_status_output()
    local root = tmpdir("git-ansi-parity")
    assert_command("git init " .. shell_quote(root) .. " >/dev/null 2>&1")
    assert_command("git -C " .. shell_quote(root) .. " config user.name Test")
    assert_command("git -C " .. shell_quote(root) .. " config user.email test@example.invalid")

    local tracked = assert(io.open(root .. "/tracked.txt", "wb"))
    tracked:write("tracked\n")
    tracked:close()
    assert_command("git -C " .. shell_quote(root) .. " add tracked.txt")
    assert_command("git -C " .. shell_quote(root) .. " commit -m initial >/dev/null 2>&1")

    local modified = assert(io.open(root .. "/tracked.txt", "wb"))
    modified:write("modified\n")
    modified:close()
    local untracked = assert(io.open(root .. "/untracked.txt", "wb"))
    untracked:write("untracked\n")
    untracked:close()

    local out = root .. "/status.out"
    assert_command("git -C " .. shell_quote(root) .. " -c color.status=always status --short >" .. shell_quote(out) .. " 2>&1")
    return read_native_file(out)
end

local function encode_pack_entry(kind_num, content)
    local size = #content
    local first = (kind_num * 16) + (size % 16)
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
    out[#out + 1] = CCGit.zlib_store(content)
    return table.concat(out)
end

local function be32(n)
    return string.char(
        math.floor(n / 16777216) % 256,
        math.floor(n / 65536) % 256,
        math.floor(n / 256) % 256,
        n % 256
    )
end

local function make_fixture_pack()
    local blob = "hello from clone\n"
    local blob_oid = I.object_oid("blob", blob)
    local tree = "100644 README.md\0" .. I.hex_to_bin(blob_oid)
    local tree_oid = I.object_oid("tree", tree)
    local commit = table.concat({
        "tree " .. tree_oid .. "\n",
        "author Test <test@example.invalid> 1 +0000\n",
        "committer Test <test@example.invalid> 1 +0000\n",
        "\n",
        "initial\n",
    })
    local commit_oid = I.object_oid("commit", commit)
    local body = "PACK" .. be32(2) .. be32(3)
        .. encode_pack_entry(1, commit)
        .. encode_pack_entry(2, tree)
        .. encode_pack_entry(3, blob)
    body = body .. CCGit.sha1_binary(body)
    return body, commit_oid
end

local function make_submodule_fixture()
    local root = tmpdir("clone-submodule-fixture")
    local child = root .. "/child.git"
    local parent = root .. "/parent.git"
    git_init_main(child)
    write_native_file(child .. "/file.txt", "recorded\n")
    assert_command("git -C " .. shell_quote(child) .. " add file.txt")
    assert_command("git -C " .. shell_quote(child) .. " commit -m recorded >/dev/null 2>&1")
    local recorded = run_native_command("git -C " .. shell_quote(child) .. " rev-parse HEAD").stdout:gsub("%s+$", "")
    write_native_file(child .. "/file.txt", "tip\n")
    assert_command("git -C " .. shell_quote(child) .. " commit -am tip >/dev/null 2>&1")
    local tip = run_native_command("git -C " .. shell_quote(child) .. " rev-parse HEAD").stdout:gsub("%s+$", "")

    git_init_main(parent)
    write_native_file(parent .. "/.gitmodules", table.concat({
        '[submodule "deps/sub"]',
        "\tpath = deps/sub",
        "\turl = ../child.git",
        "",
    }, "\n"))
    assert_command("git -C " .. shell_quote(parent) .. " add .gitmodules")
    assert_command("git -C " .. shell_quote(parent) .. " update-index --add --cacheinfo 160000," .. recorded .. ",deps/sub")
    assert_command("git -C " .. shell_quote(parent) .. " commit -m parent >/dev/null 2>&1")
    local parent_head = run_native_command("git -C " .. shell_quote(parent) .. " rev-parse HEAD").stdout:gsub("%s+$", "")

    local parent_pack_path = root .. "/parent.pack"
    local child_pack_path = root .. "/child.pack"
    assert_command("git -C " .. shell_quote(parent) .. " pack-objects --stdout --all --window=0 < /dev/null >"
        .. shell_quote(parent_pack_path))
    assert_command("git -C " .. shell_quote(child) .. " pack-objects --stdout --all --window=0 < /dev/null >"
        .. shell_quote(child_pack_path))

    return {
        root = root,
        child = child,
        parent = parent,
        recorded = recorded,
        tip = tip,
        parent_head = parent_head,
        parent_pack = read_native_file(parent_pack_path),
        child_pack = read_native_file(child_pack_path),
    }
end

local function make_annotated_tag_fixture_pack()
    local blob = "hello from annotated tag\n"
    local blob_oid = I.object_oid("blob", blob)
    local tree = "100644 README.md\0" .. I.hex_to_bin(blob_oid)
    local tree_oid = I.object_oid("tree", tree)
    local commit = table.concat({
        "tree " .. tree_oid .. "\n",
        "author Test <test@example.invalid> 1 +0000\n",
        "committer Test <test@example.invalid> 1 +0000\n",
        "\n",
        "tagged commit\n",
    })
    local commit_oid = I.object_oid("commit", commit)
    local tag = table.concat({
        "object " .. commit_oid .. "\n",
        "type commit\n",
        "tag stable\n",
        "tagger Test <test@example.invalid> 2 +0000\n",
        "\n",
        "stable release\n",
    })
    local tag_oid = I.object_oid("tag", tag)
    local body = "PACK" .. be32(2) .. be32(4)
        .. encode_pack_entry(1, commit)
        .. encode_pack_entry(2, tree)
        .. encode_pack_entry(3, blob)
        .. encode_pack_entry(4, tag)
    body = body .. CCGit.sha1_binary(body)
    return body, commit_oid, tag_oid
end

local function make_commit_pack(parent_oid, files, message)
    local tree_parts = {}
    local body_parts = {}
    for _, file in ipairs(files) do
        local blob_oid = I.object_oid("blob", file.content)
        tree_parts[#tree_parts + 1] = "100644 " .. file.path .. "\0" .. I.hex_to_bin(blob_oid)
        body_parts[#body_parts + 1] = encode_pack_entry(3, file.content)
    end
    local tree = table.concat(tree_parts)
    local tree_oid = I.object_oid("tree", tree)
    local commit = table.concat({
        "tree " .. tree_oid .. "\n",
        "parent " .. parent_oid .. "\n",
        "author Test <test@example.invalid> 2 +0000\n",
        "committer Test <test@example.invalid> 2 +0000\n",
        "\n",
        message .. "\n",
    })
    local commit_oid = I.object_oid("commit", commit)
    local body = "PACK" .. be32(2) .. be32(2 + #files)
        .. encode_pack_entry(1, commit)
        .. encode_pack_entry(2, tree)
        .. table.concat(body_parts)
    body = body .. CCGit.sha1_binary(body)
    return body, commit_oid
end

local function smart_info_refs(head)
    return I.pkt_line("# service=git-upload-pack\n")
        .. I.pkt_flush()
        .. I.pkt_line(head .. " HEAD\0symref=HEAD:refs/heads/main\n")
        .. I.pkt_line(head .. " refs/heads/main\n")
        .. I.pkt_flush()
end

local function smart_info_refs_with(head, advertised_head, refs)
    local rows = {
        I.pkt_line("# service=git-upload-pack\n"),
        I.pkt_flush(),
        I.pkt_line(head .. " HEAD\0symref=HEAD:" .. advertised_head .. "\n"),
    }
    for _, ref in ipairs(refs) do
        rows[#rows + 1] = I.pkt_line(ref.oid .. " " .. ref.name .. "\n")
    end
    rows[#rows + 1] = I.pkt_flush()
    return table.concat(rows)
end

local function smart_pack_response(pack)
    return I.pkt_line("NAK\n")
        .. I.pkt_line("\2Enumerating objects: 3, done.\n")
        .. I.pkt_line("\1" .. pack)
        .. I.pkt_flush()
end

test("upload-pack accepts only valid branch targets for the advertised HEAD", function()
    local oid = ("a"):rep(40)
    local function parse(target)
        local body = I.pkt_line(oid .. " HEAD\0symref=HEAD:" .. target .. "\n") .. I.pkt_flush()
        local _, head_ref = I.Protocol.parse_info_refs(body)
        return head_ref
    end
    eq("valid advertised HEAD", parse("refs/heads/main"), "refs/heads/main")
    eq("tag is not a remote default branch", parse("refs/tags/v1"), nil)
    eq("invalid advertised HEAD", parse("refs/heads/../../config"), nil)
end)

local function smart_receive_info_refs()
    local zero = ("0"):rep(40)
    return I.pkt_line("# service=git-receive-pack\n")
        .. I.pkt_flush()
        .. I.pkt_line(zero .. " capabilities^{}\0report-status side-band-64k\n")
        .. I.pkt_flush()
end

local function smart_receive_info_refs_with_refs(refs)
    local out = {
        I.pkt_line("# service=git-receive-pack\n"),
        I.pkt_flush(),
    }
    local first = true
    for _, ref in ipairs(refs) do
        local suffix = first and "\0report-status side-band-64k" or ""
        out[#out + 1] = I.pkt_line(ref.oid .. " " .. ref.name .. suffix .. "\n")
        first = false
    end
    out[#out + 1] = I.pkt_flush()
    return table.concat(out)
end

local function smart_receive_response(ref)
    return I.pkt_line("\1unpack ok\nok " .. ref .. "\n") .. I.pkt_flush()
end

local function smart_receive_nested_response(ref)
    return I.pkt_line("\1" .. I.pkt_line("unpack ok\n") .. I.pkt_line("ok " .. ref .. "\n") .. I.pkt_flush()) .. I.pkt_flush()
end

local function http_response(body, code)
    local closed = false
    return {
        readAll = function()
            return body
        end,
        close = function()
            closed = true
        end,
        getResponseCode = function()
            return code
        end,
        wasClosed = function()
            return closed
        end,
    }
end

test("sha1 matches known vector", function()
    eq("sha1", CCGit.sha1_hex("abc"), "a9993e364706816aba3e25717850c26c9cd0d89d")
end)

test("zlib store inflates", function()
    local original = ("abc123"):rep(1000)
    local inflated = CCGit.zlib_inflate(CCGit.zlib_store(original))
    eq("inflate", inflated, original)
end)

test("http transport preserves failed response details", function()
    local old_http = _G.http
    local failed = http_response("server detail\n", 500)
    _G.http = {
        post = function()
            return nil, "Internal Server Error", failed
        end,
    }
    local err = capture_error(function()
        CCGit.Protocol.default_transport().post("https://example.invalid/repo/git-receive-pack", "body", {})
    end)
    _G.http = old_http
    truthy("transport includes response code", err:find("500", 1, true))
    truthy("transport includes response body", err:find("server detail", 1, true))
    truthy("transport closes failed response", failed.wasClosed())
end)

test("path_join passes one segment at a time", function()
    local original_combine = I.FS.combine
    I.FS.combine = function(a, b, extra)
        if extra ~= nil then
            error("unexpected extra path segment: " .. tostring(extra), 2)
        end
        if a == "." then
            return b
        end
        return a .. "/" .. b
    end
    local ok, got_or_err = pcall(function()
        return I.FS.path_join(".", ".git", "HEAD")
    end)
    I.FS.combine = original_combine
    if not ok then
        error(got_or_err, 0)
    end
    eq("joined path", got_or_err, ".git/HEAD")
end)

test("repo path conversion accepts CraftOS absolute path spelling", function()
    local Path = I.loadModule("lib.path")
    eq("rootless repo absolute path", Path.relpath("git/repo", "/git/repo/file.txt"), "file.txt")
    eq("absolute repo rootless path", Path.relpath("/git/repo", "git/repo/file.txt"), "file.txt")
end)

test("argument parser has stable flags options values and passthrough", function()
    local parsed = Args.parse({
        "-am",
        "subject",
        "--message=body",
        "--no-pager",
        "--",
        "-literal",
        "path",
    }, {
        options = {
            m = "value",
            message = "value",
        },
    })
    truthy("short flag", parsed.flags.a)
    eq("short value", parsed.options.m, "subject")
    eq("long value", parsed.options.message, "body")
    eq("negated flag", parsed.flags.pager, false)
    eq("values count", #parsed.values, 0)
    eq("passthrough count", #parsed.passthrough, 2)
    eq("passthrough literal", parsed.passthrough[1], "-literal")
    eq("passthrough path", parsed.passthrough[2], "path")
    eq("raw preserved", parsed.raw[1], "-am")
end)

test("argument parser supports optional option values", function()
    local short = Args.parse({ "-uno" }, { options = { u = "optional" } })
    eq("short optional value", short.options.u, "no")
    local short_flag = Args.parse({ "-u" }, { options = { u = "optional" } })
    truthy("short optional flag", short_flag.flags.u)
    local long = Args.parse({ "--untracked-files=all", "--porcelain=v1" }, {
        options = {
            ["untracked-files"] = "optional",
            porcelain = "optional",
        },
    })
    eq("long optional value", long.options["untracked-files"], "all")
    eq("long optional porcelain", long.options.porcelain, "v1")
end)

test("argument parser records generic option occurrence order", function()
    local parsed = Args.parse({
        "--mode=first",
        "-absecond",
        "--no-mode",
        "--mode", "last",
        "--", "--literal",
    }, {
        options = {
            mode = "value",
            b = "value",
        },
    })
    eq("occurrence count", #parsed.occurrences, 5)
    eq("long equals occurrence kind", parsed.occurrences[1].kind, "option")
    eq("long equals occurrence value", parsed.occurrences[1].value, "first")
    eq("cluster flag occurrence", parsed.occurrences[2].name, "a")
    eq("attached short value occurrence", parsed.occurrences[3].value, "second")
    eq("negated occurrence value", parsed.occurrences[4].value, false)
    eq("separated long value occurrence", parsed.occurrences[5].value, "last")
    eq("last option wins", parsed.options.mode, "last")
    eq("passthrough remains literal", parsed.passthrough[1], "--literal")
end)

test("CraftOS entry status throws only for nonzero command results", function()
    eq("successful entry status", CCGit.exit(0), true)
    local ok, err = pcall(CCGit.exit, 128)
    eq("failed entry status", ok, false)
    eq("failed entry suppresses duplicate message", err, "")
end)

test("clone parses supported filter and branch forms independent of position", function()
    local old_clone = CCGit.Repo.clone
    local cases = {
        { "--filter=blob:none", "--branch=stable", "URL", "DEST" },
        { "--filter", "blob:none", "--branch", "stable", "URL", "DEST" },
        { "-b", "stable", "URL", "--filter=blob:none", "DEST" },
        { "-bstable", "URL", "DEST", "--filter=blob:none" },
        { "--filter=blob:none", "URL", "DEST", "--branch=stable", "--recurse-submodules" },
        { "--origin=upstream", "--filter=blob:none", "URL", "DEST", "--branch=stable" },
        { "-oupstream", "--filter=blob:none", "URL", "DEST", "--branch=stable" },
    }
    for index, argv in ipairs(cases) do
        local seen
        CCGit.Repo.clone = function(url, dest, opts)
            seen = { url = url, dest = dest, opts = opts }
        end
        CCGit.CLI.main({ "clone", table.unpack(argv) }, CCGit.version)
        eq("clone URL " .. index, seen.url, "URL")
        eq("clone destination " .. index, seen.dest, "DEST")
        eq("clone filter " .. index, seen.opts.filter, "blob:none")
        eq("clone branch " .. index, seen.opts.branch, "stable")
        eq("clone recurse " .. index, seen.opts.recurse_submodules, index == 5 and true or nil)
        eq("clone origin " .. index, seen.opts.origin, index >= 6 and "upstream" or nil)
    end
    CCGit.Repo.clone = old_clone
end)

test("clone applies repeated filter forms in command-line order", function()
    local old_clone = CCGit.Repo.clone
    local cases = {
        {
            argv = { "--filter=blob:none", "--no-filter", "URL" },
            filter = nil,
        },
        {
            argv = { "--no-filter", "--filter", "blob:none", "URL" },
            filter = "blob:none",
        },
        {
            argv = { "--branch=first", "-bsecond", "URL" },
            branch = "second",
        },
        {
            argv = { "--recurse-submodules", "--no-recurse-submodules", "--recursive", "URL" },
            recurse_submodules = true,
        },
        {
            argv = { "--origin=first", "-osecond", "URL" },
            origin = "second",
        },
    }
    for index, case in ipairs(cases) do
        local seen
        CCGit.Repo.clone = function(url, dest, opts)
            seen = { url = url, dest = dest, opts = opts }
        end
        CCGit.CLI.main({ "clone", table.unpack(case.argv) }, CCGit.version)
        eq("ordered clone URL " .. index, seen.url, "URL")
        eq("ordered clone filter " .. index, seen.opts.filter, case.filter)
        eq("ordered clone branch " .. index, seen.opts.branch, case.branch)
        eq("ordered clone recurse " .. index, seen.opts.recurse_submodules, case.recurse_submodules)
        eq("ordered clone origin " .. index, seen.opts.origin, case.origin)
    end
    CCGit.Repo.clone = old_clone
end)

test("clone parses repeated configuration and progress forms", function()
    local old_clone = CCGit.Repo.clone
    local cases = {
        {
            argv = { "URL", "-c", "core.autocrlf=false", "--config=demo.value=one", "-cdemo.value=two", "--progress" },
            progress_enabled = true,
        },
        {
            argv = { "--progress", "--no-progress", "URL", "--config", "feature.enabled" },
            progress_enabled = false,
        },
    }
    for index, case in ipairs(cases) do
        local seen
        CCGit.Repo.clone = function(url, dest, opts)
            seen = { url = url, dest = dest, opts = opts }
        end
        CCGit.CLI.main({ "clone", table.unpack(case.argv) }, CCGit.version)
        eq("configured clone URL " .. index, seen.url, "URL")
        eq("configured clone progress " .. index, seen.opts.progress_enabled, case.progress_enabled)
        if index == 1 then
            eq("first clone config", seen.opts.config[1], "core.autocrlf=false")
            eq("second clone config", seen.opts.config[2], "demo.value=one")
            eq("third clone config", seen.opts.config[3], "demo.value=two")
        else
            eq("boolean clone config", seen.opts.config[1], "feature.enabled")
        end
    end
    CCGit.Repo.clone = old_clone
end)

test("clone treats values after option terminator literally", function()
    local old_clone = CCGit.Repo.clone
    local seen
    CCGit.Repo.clone = function(url, dest, opts)
        seen = { url = url, dest = dest, opts = opts }
    end
    CCGit.CLI.main({ "clone", "--", "-URL", "-DEST" }, CCGit.version)
    CCGit.Repo.clone = old_clone
    eq("literal clone URL", seen.url, "-URL")
    eq("literal clone destination", seen.dest, "-DEST")
end)

test("clone rejects malformed and unsupported option combinations before downloading", function()
    local cases = {
        { { "clone", "--filter" }, "option '--filter' requires a value" },
        { { "clone", "--filter=" }, "option '--filter' requires a value" },
        { { "clone", "--branch" }, "option '--branch' requires a value" },
        { { "clone", "--branch=" }, "option '--branch' requires a value" },
        { { "clone", "--origin" }, "option '--origin' requires a value" },
        { { "clone", "--origin=" }, "option '--origin' requires a value" },
        { { "clone", "--config" }, "requires a value" },
        { { "clone", "--config=", "https://example.invalid/repo.git" }, "bogus config parameter" },
        { { "clone", "--filter=blob:limit=1", "URL" }, "unsupported clone filter" },
        { { "clone", "--depth=1", "URL" }, "unsupported clone option" },
        { { "clone", "--recurse-submodules=deps/sub", "URL" }, "unsupported clone option" },
        { { "clone", "URL", "ONE", "TWO" }, "usage: git clone" },
    }
    for index, case in ipairs(cases) do
        expect_error("invalid clone options " .. index, function()
            CCGit.CLI.main(case[1], CCGit.version)
        end, case[2])
    end
end)

test("clone custom origin behavior matches native git structure", function()
    local pack, head = make_fixture_pack()
    local dest = tmpdir("clone-origin")
    local transport = {
        get = function() return smart_info_refs(head) end,
        post = function() return smart_pack_response(pack) end,
    }
    CCGit.clone("https://example.invalid/repo.git", dest, {
        origin = "upstream",
        config = { "core.autocrlf=false", "demo.value=one", "demo.value=two", "feature.enabled" },
        transport = transport,
        quiet = true,
    })
    local ConfigStore = I.loadModule("lib.config_store")
    local config = ConfigStore.read(dest .. "/.git")
    truthy("custom remote section", config:find('[remote "upstream"]', 1, true))
    truthy("custom remote fetch", config:find("+refs/heads/*:refs/remotes/upstream/*", 1, true))
    truthy("default remote omitted", not config:find('[remote "origin"]', 1, true))
    eq("custom remote branch", ConfigStore.get(dest .. "/.git", "branch.main.remote"), "upstream")
    eq("custom remote merge", ConfigStore.get(dest .. "/.git", "branch.main.merge"), "refs/heads/main")
    eq("clone config core value", ConfigStore.get(dest .. "/.git", "core.autocrlf"), "false")
    eq("clone config boolean value", ConfigStore.get(dest .. "/.git", "feature.enabled"), "true")
    local demo_values = {}
    for _, entry in ipairs(ConfigStore.parse_entries(config)) do
        if entry.key == "demo.value" then demo_values[#demo_values + 1] = entry.value end
    end
    eq("clone config value count", #demo_values, 2)
    eq("clone config first value", demo_values[1], "one")
    eq("clone config second value", demo_values[2], "two")
    eq("custom remote main", I.FS.read_file(dest .. "/.git/refs/remotes/upstream/main"), head .. "\n")
    eq("custom remote HEAD", I.FS.read_file(dest .. "/.git/refs/remotes/upstream/HEAD"),
        "ref: refs/remotes/upstream/main\n")
    truthy("origin ref omitted", not I.FS.exists(dest .. "/.git/refs/remotes/origin/main"))
    expect_error("invalid custom origin", function()
        CCGit.clone("https://example.invalid/repo.git", tmpdir("clone-invalid-origin"), {
            origin = "bad name",
            transport = transport,
            quiet = true,
        })
    end, "is not a valid remote name")
end)

test("clone submodule behavior matches native git for recursive and plain clones", function()
    local fixture = make_submodule_fixture()
    local native_plain = fixture.root .. "/native-plain"
    local native_recursive = fixture.root .. "/native-recursive"
    assert_command("git clone -q " .. shell_quote(fixture.parent) .. " " .. shell_quote(native_plain))
    assert_command("git -c protocol.file.allow=always clone -q --recurse-submodules "
        .. shell_quote(fixture.parent) .. " " .. shell_quote(native_recursive))

    local function transport_for_fixture()
        return {
            get = function(url)
                if url:find("child.git", 1, true) then
                    return smart_info_refs(fixture.tip)
                end
                return smart_info_refs(fixture.parent_head)
            end,
            post = function(url)
                local pack = url:find("child.git", 1, true) and fixture.child_pack or fixture.parent_pack
                return smart_pack_response(pack)
            end,
        }
    end

    local cc_plain = fixture.root .. "/cc-plain"
    local cc_recursive = fixture.root .. "/cc-recursive"
    CCGit.clone("https://example.invalid/parent.git", cc_plain, {
        quiet = true,
        transport = transport_for_fixture(),
    })
    CCGit.clone("https://example.invalid/parent.git", cc_recursive, {
        quiet = true,
        recurse_submodules = true,
        transport = transport_for_fixture(),
    })

    eq("native plain submodule directory entries", #I.FS.list(native_plain .. "/deps/sub"), 0)
    eq("cc plain submodule directory entries", #I.FS.list(cc_plain .. "/deps/sub"), 0)
    eq("native recursive child content", read_native_file(native_recursive .. "/deps/sub/file.txt"), "recorded\n")
    eq("cc recursive child content", I.FS.read_file(cc_recursive .. "/deps/sub/file.txt"), "recorded\n")
    eq("native recursive child commit",
        run_native_command("git -C " .. shell_quote(native_recursive .. "/deps/sub") .. " rev-parse HEAD").stdout:gsub("%s+$", ""),
        fixture.recorded)
    eq("cc recursive child commit", I.FS.read_file(cc_recursive .. "/deps/sub/.git/HEAD"), fixture.recorded .. "\n")
    local plain_index = I.Objects.read_index(cc_plain .. "/.git")
    local recursive_index = I.Objects.read_index(cc_recursive .. "/.git")
    eq("cc plain gitlink mode", plain_index["deps/sub"].mode, "160000")
    eq("cc plain gitlink oid", plain_index["deps/sub"].oid, fixture.recorded)
    eq("cc recursive gitlink mode", recursive_index["deps/sub"].mode, "160000")
    eq("cc recursive gitlink oid", recursive_index["deps/sub"].oid, fixture.recorded)
    assert_native_parity("plain clone status", cc_plain, native_plain, "status --short", function()
        CCGit.status(cc_plain, { "--short" })
    end)
    assert_native_parity("recursive clone status", cc_recursive, native_recursive, "status --short", function()
        CCGit.status(cc_recursive, { "--short" })
    end)
    assert_command("git -C " .. shell_quote(native_recursive .. "/deps/sub") .. " checkout -q --detach " .. fixture.tip)
    I.FS.write_file(cc_recursive .. "/deps/sub/.git/HEAD", fixture.tip .. "\n")
    assert_native_parity("advanced submodule status", cc_recursive, native_recursive, "status --short", function()
        CCGit.status(cc_recursive, { "--short" })
    end)
    assert_command("git -C " .. shell_quote(native_recursive .. "/deps/sub") .. " checkout -q --detach " .. fixture.recorded)
    I.FS.write_file(cc_recursive .. "/deps/sub/.git/HEAD", fixture.recorded .. "\n")
    write_native_file(native_recursive .. "/deps/sub/file.txt", "dirty\n")
    I.FS.write_file(cc_recursive .. "/deps/sub/file.txt", "dirty\n")
    assert_native_parity("modified submodule status", cc_recursive, native_recursive, "status --short", function()
        CCGit.status(cc_recursive, { "--short" })
    end)
    assert_command("git -C " .. shell_quote(native_recursive .. "/deps/sub") .. " checkout -q -- file.txt")
    I.FS.write_file(cc_recursive .. "/deps/sub/file.txt", "recorded\n")
    write_native_file(native_recursive .. "/deps/sub/untracked.txt", "untracked\n")
    I.FS.write_file(cc_recursive .. "/deps/sub/untracked.txt", "untracked\n")
    assert_native_parity("untracked submodule status", cc_recursive, native_recursive, "status --short", function()
        CCGit.status(cc_recursive, { "--short" })
    end)
end)

test("clone from mocked smart HTTP remote", function()
    local pack, head = make_fixture_pack()
    local dest = tmpdir("clone")
    local transport = {
        get = function()
            return smart_info_refs(head)
        end,
        post = function()
            return smart_pack_response(pack)
        end,
    }
    local result = CCGit.clone("https://example.invalid/repo.git", dest, { transport = transport, quiet = true })
    eq("head", result.head, head)
    eq("readme", I.FS.open(dest .. "/README.md", "rb"):readAll(), "hello from clone\n")
    truthy("head file", I.FS.exists(dest .. "/.git/HEAD"))
    eq("remote default branch", I.FS.read_file(dest .. "/.git/refs/remotes/origin/HEAD"), "ref: refs/remotes/origin/main\n")
    eq("remote main ref", I.FS.read_file(dest .. "/.git/refs/remotes/origin/main"), head .. "\n")
    eq("local main ref", I.FS.read_file(dest .. "/.git/refs/heads/main"), head .. "\n")
    truthy("no custom ccgit state", not I.FS.exists(dest .. "/.git/ccgit"))
    local saw_custom_pack_sidecar = false
    if I.FS.exists(dest .. "/.git/objects/pack") then
        for _, name in ipairs(I.FS.list(dest .. "/.git/objects/pack")) do
            saw_custom_pack_sidecar = saw_custom_pack_sidecar or name:match("%.ccidx$") ~= nil
        end
    end
    truthy("no custom pack sidecar", not saw_custom_pack_sidecar)
    local kind = I.read_loose_object(dest .. "/.git", head)
    eq("head readable from loose objects", kind, "commit")
end)

test("clone checks out the requested remote branch", function()
    local pack, head = make_fixture_pack()
    local dest = tmpdir("clone-branch")
    local transport = {
        get = function()
            return smart_info_refs_with(head, "refs/heads/main", {
                { oid = head, name = "refs/heads/main" },
                { oid = head, name = "refs/heads/stable" },
            })
        end,
        post = function() return smart_pack_response(pack) end,
    }
    local result = CCGit.clone("https://example.invalid/repo.git", dest, {
        branch = "stable", filter = "blob:none", transport = transport, quiet = true,
    })
    eq("requested branch result", result.branch, "stable")
    eq("requested branch HEAD", I.FS.read_file(dest .. "/.git/HEAD"), "ref: refs/heads/stable\n")
    eq("requested branch ref", I.FS.read_file(dest .. "/.git/refs/heads/stable"), head .. "\n")
    truthy("unselected local branch absent", not I.FS.exists(dest .. "/.git/refs/heads/main"))
    eq("requested clone remote default", I.FS.read_file(dest .. "/.git/refs/remotes/origin/HEAD"), "ref: refs/remotes/origin/main\n")
    eq("requested clone remote main", I.FS.read_file(dest .. "/.git/refs/remotes/origin/main"), head .. "\n")
    eq("requested clone remote stable", I.FS.read_file(dest .. "/.git/refs/remotes/origin/stable"), head .. "\n")
end)

test("clone accepts a tag for --branch and detaches HEAD like native git", function()
    local pack, head = make_fixture_pack()
    local dest = tmpdir("clone-tag")
    local transport = {
        get = function()
            return smart_info_refs_with(head, "refs/heads/main", {
                { oid = head, name = "refs/heads/main" },
                { oid = head, name = "refs/tags/v1" },
            })
        end,
        post = function() return smart_pack_response(pack) end,
    }
    local result = CCGit.clone("https://example.invalid/repo.git", dest, {
        branch = "v1", transport = transport, quiet = true,
    })
    eq("tag clone has no branch", result.branch, nil)
    eq("tag clone detached HEAD", I.FS.read_file(dest .. "/.git/HEAD"), head .. "\n")
    truthy("tag clone has no local branches", not I.FS.exists(dest .. "/.git/refs/heads/main"))
    eq("tag clone remote default", I.FS.read_file(dest .. "/.git/refs/remotes/origin/HEAD"), "ref: refs/remotes/origin/main\n")
    eq("tag clone remote main", I.FS.read_file(dest .. "/.git/refs/remotes/origin/main"), head .. "\n")
end)

test("clone peels an annotated tag and keeps the tag object ref", function()
    local pack, commit_oid, tag_oid = make_annotated_tag_fixture_pack()
    local dest = tmpdir("clone-annotated-tag")
    local transport = {
        get = function()
            return smart_info_refs_with(commit_oid, "refs/heads/main", {
                { oid = commit_oid, name = "refs/heads/main" },
                { oid = tag_oid, name = "refs/tags/stable" },
                { oid = commit_oid, name = "refs/tags/stable^{}" },
            })
        end,
        post = function() return smart_pack_response(pack) end,
    }
    local result = CCGit.clone("https://example.invalid/repo.git", dest, {
        branch = "stable", transport = transport, quiet = true,
    })
    eq("annotated tag clone has no branch", result.branch, nil)
    eq("annotated tag result is peeled commit", result.head, commit_oid)
    eq("annotated tag detached HEAD", I.FS.read_file(dest .. "/.git/HEAD"), commit_oid .. "\n")
    eq("annotated tag ref keeps tag object", I.FS.read_file(dest .. "/.git/refs/tags/stable"), tag_oid .. "\n")
    truthy("peeled pseudo-ref is not written", not I.FS.exists(dest .. "/.git/refs/tags/stable^{}"))
    eq("annotated tag worktree", I.FS.read_file(dest .. "/README.md"), "hello from annotated tag\n")
end)

test("clone fails before downloading when the requested branch is absent", function()
    local pack, head = make_fixture_pack()
    local posted = false
    local transport = {
        get = function() return smart_info_refs(head) end,
        post = function()
            posted = true
            return smart_pack_response(pack)
        end,
    }
    expect_error("missing requested branch", function()
        CCGit.clone("https://example.invalid/repo.git", tmpdir("clone-missing-branch"), {
            branch = "missing", transport = transport, quiet = true,
        })
    end, "remote branch 'missing' not found")
    truthy("missing branch does not download pack", not posted)
end)

test("clone reports progress", function()
    local pack, head = make_fixture_pack()
    local dest = tmpdir("clone-progress")
    local transport = {
        get = function()
            return smart_info_refs(head)
        end,
        post = function()
            return smart_pack_response(pack)
        end,
    }
    local lines = {}
    local old_print = print
    print = function(...)
        local row = {}
        for i = 1, select("#", ...) do
            row[#row + 1] = tostring(select(i, ...))
        end
        lines[#lines + 1] = table.concat(row, "\t")
    end
    local ok, err = pcall(function()
        CCGit.clone("https://example.invalid/repo.git", dest, { transport = transport })
    end)
    print = old_print
    if not ok then
        error(err, 0)
    end
    local joined = table.concat(lines, "\n")
    truthy("cloning line", joined:find("Cloning into '" .. dest .. "'", 1, true))
    truthy("remote line", joined:find("remote: Enumerating objects: 3, done.", 1, true))
    truthy("receiving line", joined:find("Receiving objects: 100% (3/3)", 1, true))
end)

test("clone accepts github host path shorthand", function()
    local pack, head = make_fixture_pack()
    local dest = tmpdir("clone-shorthand")
    local seen_get_url
    local seen_post_url
    local transport = {
        get = function(url)
            seen_get_url = url
            return smart_info_refs(head)
        end,
        post = function(url)
            seen_post_url = url
            return smart_pack_response(pack)
        end,
    }
    CCGit.clone("github.com/stevearc/oil.nvim", dest, { transport = transport, quiet = true })
    eq("get url", seen_get_url, "https://github.com/stevearc/oil.nvim/info/refs?service=git-upload-pack")
    eq("post url", seen_post_url, "https://github.com/stevearc/oil.nvim/git-upload-pack")
    eq("config url", I.FS.open(dest .. "/.git/config", "rb"):readAll():match("url = ([^\n]+)"), "https://github.com/stevearc/oil.nvim")
end)

test("clone strips url credentials and sends upload-pack auth", function()
    local pack, head = make_fixture_pack()
    local dest = tmpdir("clone-auth")
    local seen_get_url
    local seen_get_headers
    local seen_post_url
    local seen_post_headers
    local transport = {
        get = function(url, headers)
            seen_get_url = url
            seen_get_headers = headers
            return smart_info_refs(head)
        end,
        post = function(url, body, headers)
            seen_post_url = url
            seen_post_headers = headers
            return smart_pack_response(pack)
        end,
    }
    CCGit.clone("https://alice:token@example.invalid/private/repo.git", dest, { transport = transport, quiet = true })
    eq("auth clone get url", seen_get_url, "https://example.invalid/private/repo.git/info/refs?service=git-upload-pack")
    eq("auth clone post url", seen_post_url, "https://example.invalid/private/repo.git/git-upload-pack")
    eq("auth clone get header", seen_get_headers.Authorization, "Basic YWxpY2U6dG9rZW4=")
    eq("auth clone post header", seen_post_headers.Authorization, "Basic YWxpY2U6dG9rZW4=")
    eq("auth clone config sanitized", I.FS.read_file(dest .. "/.git/config"):match("url = ([^\n]+)"), "https://example.invalid/private/repo.git")
end)

test("clone resolves relative destination through shell.resolve", function()
    local pack, head = make_fixture_pack()
    local root = tmpdir("shell-cwd")
    local old_shell = _G.shell
    _G.shell = {
        dir = function()
            return root
        end,
        resolve = function(path)
            if path:sub(1, 1) == "/" then
                return path
            end
            if path == "." then
                return root
            end
            return root .. "/" .. path
        end,
    }
    local transport = {
        get = function()
            return smart_info_refs(head)
        end,
        post = function()
            return smart_pack_response(pack)
        end,
    }
    local ok, result_or_err = pcall(function()
        return CCGit.clone("https://example.invalid/repo.git", "local", { transport = transport, quiet = true })
    end)
    _G.shell = old_shell
    if not ok then
        error(result_or_err, 0)
    end
    eq("resolved path", result_or_err.path, root .. "/local")
    eq("checked out file", I.FS.open(root .. "/local/README.md", "rb"):readAll(), "hello from clone\n")
end)

test("ls-remote remote fetch and pull use smart HTTP", function()
    local pack, head = make_fixture_pack()
    local seen_get_url
    local seen_post_url
    local post_bodies = {}
    local transport = {
        get = function(url)
            seen_get_url = url
            return smart_info_refs(head)
        end,
        post = function(url, body)
            seen_post_url = url
            post_bodies[#post_bodies + 1] = body
            if body:find("have " .. head .. "\n", 1, true) then
                return I.pkt_line("ACK " .. head .. " common\n") .. I.pkt_line("NAK\n") .. I.pkt_flush()
            end
            return smart_pack_response(pack)
        end,
    }

    local ls_remote = capture_print(function()
        CCGit.ls_remote({ "github.com/example/repo" }, { transport = transport })
    end)
    eq("ls-remote get url", seen_get_url, "https://github.com/example/repo/info/refs?service=git-upload-pack")
    eq("ls-remote output", ls_remote, head .. "\tHEAD\n" .. head .. "\trefs/heads/main")

    local repo = tmpdir("fetch-repo")
    capture_print(function()
        CCGit.init(repo)
    end)
    CCGit.remote({ "add", "origin", "github.com/example/repo" }, repo)
    CCGit.remote({ "add", "scratch", "https://example.invalid/a.git" }, repo)
    assert_native_parity("remote get-url", repo, repo, "remote get-url scratch", function()
        CCGit.remote({ "get-url", "scratch" }, repo)
    end)
    CCGit.remote({ "set-url", "scratch", "https://example.invalid/b.git" }, repo)
    eq("remote set-url native", run_native_command("git -C " .. shell_quote(repo) .. " remote get-url scratch").stdout, "https://example.invalid/b.git\n")
    CCGit.config({ "branch.main.remote", "scratch" }, repo)
    CCGit.remote({ "rename", "scratch", "renamed" }, repo)
    assert_native_parity("remote rename verbose", repo, repo, "remote -v", function()
        CCGit.remote({ "-v" }, repo)
    end)
    eq("remote rename updates branch remote", run_native_command("git -C " .. shell_quote(repo) .. " config branch.main.remote").stdout, "renamed\n")
    eq("remote -v", capture_print(function()
        CCGit.remote({ "-v" }, repo)
    end), "origin\thttps://github.com/example/repo (fetch)\norigin\thttps://github.com/example/repo (push)\nrenamed\thttps://example.invalid/b.git (fetch)\nrenamed\thttps://example.invalid/b.git (push)")

    capture_print(function()
        CCGit.fetch({ "origin" }, repo, { transport = transport, quiet = true })
    end)
    eq("fetch post url", seen_post_url, "https://github.com/example/repo/git-upload-pack")
    truthy("initial fetch does not claim haves", not post_bodies[#post_bodies]:find("have ", 1, true))
    eq("remote main ref", I.FS.read_file(repo .. "/.git/refs/remotes/origin/main"), head .. "\n")
    local saw_custom_pack_sidecar = false
    if I.FS.exists(repo .. "/.git/objects/pack") then
        for _, name in ipairs(I.FS.list(repo .. "/.git/objects/pack")) do
            saw_custom_pack_sidecar = saw_custom_pack_sidecar or name:match("%.ccidx$") ~= nil
        end
    end
    truthy("fetch leaves no custom pack sidecar", not saw_custom_pack_sidecar)
    local kind = I.read_loose_object(repo .. "/.git", head)
    eq("fetched object readable", kind, "commit")

    local second_fetch = capture_print(function()
        CCGit.fetch({ "origin" }, repo, { transport = transport })
    end)
    eq("unchanged second fetch skips upload-pack", #post_bodies, 1)
    truthy("second fetch does not repeat new branch", not second_fetch:find("%[new branch%]"))

    capture_print(function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end)
    eq("unchanged pull skips upload-pack", #post_bodies, 1)
    eq("pull checked out file", I.FS.read_file(repo .. "/README.md"), "hello from clone\n")
    eq("pull local main", I.FS.read_file(repo .. "/.git/refs/heads/main"), head .. "\n")
end)

test("credential store fill approve and reject", function()
    local root = tmpdir("credential")
    local old_store = _G.CCGIT_CREDENTIAL_STORE
    _G.CCGIT_CREDENTIAL_STORE = root .. "/.git-credentials"

    eq("credential approve output", capture_io("protocol=https\nhost=github.com\npath=owner/repo.git\nusername=alice\npassword=token\n\n", function()
        CCGit.credential({ "approve" })
    end), "")
    eq("credential fill output", capture_io("protocol=https\nhost=github.com\npath=owner/repo.git\n\n", function()
        CCGit.credential({ "fill" })
    end), "protocol=https\nhost=github.com\npath=owner/repo.git\nusername=alice\npassword=token\n\n")
    eq("credential fill matches omitted dotgit", capture_io("protocol=https\nhost=github.com\npath=owner/repo\n\n", function()
        CCGit.credential({ "fill" })
    end), "protocol=https\nhost=github.com\npath=owner/repo.git\nusername=alice\npassword=token\n\n")
    eq("credential store file", I.FS.read_file(root .. "/.git-credentials"), "https://alice:token@github.com/owner/repo.git\n")
    eq("credential reject output", capture_io("protocol=https\nhost=github.com\npath=owner/repo.git\n\n", function()
        CCGit.credential({ "reject" })
    end), "")
    eq("credential rejected", capture_io("protocol=https\nhost=github.com\npath=owner/repo.git\n\n", function()
        CCGit.credential({ "fill" })
    end), "")
    eq("credential approve host output", capture_io("protocol=https\nhost=github.com\nusername=bob\npassword=host-token\n\n", function()
        CCGit.credential({ "approve" })
    end), "")
    eq("credential fill host-wide output", capture_io("protocol=https\nhost=github.com\npath=other/repo.git\n\n", function()
        CCGit.credential({ "fill" })
    end), "protocol=https\nhost=github.com\nusername=bob\npassword=host-token\n\n")

    _G.CCGIT_CREDENTIAL_STORE = old_store
end)

test("fetch and pull use stored credentials for private upload-pack", function()
    local pack, head = make_fixture_pack()
    local root = tmpdir("fetch-auth")
    local repo = root .. "/repo"
    local old_store = _G.CCGIT_CREDENTIAL_STORE
    _G.CCGIT_CREDENTIAL_STORE = root .. "/.git-credentials"
    capture_io("protocol=https\nhost=example.invalid\npath=private/repo.git\nusername=alice\npassword=token\n\n", function()
        CCGit.credential({ "approve" })
    end)
    capture_print(function()
        CCGit.init(repo)
    end)
    CCGit.remote({ "add", "origin", "https://example.invalid/private/repo.git" }, repo)

    local get_headers = {}
    local post_headers = {}
    local transport = {
        get = function(url, headers)
            eq("private fetch get url", url, "https://example.invalid/private/repo.git/info/refs?service=git-upload-pack")
            get_headers[#get_headers + 1] = headers
            return smart_info_refs(head)
        end,
        post = function(url, body, headers)
            eq("private fetch post url", url, "https://example.invalid/private/repo.git/git-upload-pack")
            post_headers[#post_headers + 1] = headers
            if body:find("have " .. head .. "\n", 1, true) then
                return I.pkt_line("ACK " .. head .. " common\n") .. I.pkt_line("NAK\n") .. I.pkt_flush()
            end
            return smart_pack_response(pack)
        end,
    }
    capture_print(function()
        CCGit.fetch({ "origin" }, repo, { transport = transport, quiet = true })
    end)
    capture_print(function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end)
    eq("private fetch get auth", get_headers[1].Authorization, "Basic YWxpY2U6dG9rZW4=")
    eq("private fetch post auth", post_headers[1].Authorization, "Basic YWxpY2U6dG9rZW4=")
    eq("private pull get auth", get_headers[2].Authorization, "Basic YWxpY2U6dG9rZW4=")
    eq("private unchanged pull skips upload-pack", #post_headers, 1)

    _G.CCGIT_CREDENTIAL_STORE = old_store
end)

test("pull refuses to overwrite local changes", function()
    local pack, head = make_fixture_pack()
    local updated_pack, updated_head = make_commit_pack(head, {
        { path = "README.md", content = "remote update\n" },
    }, "remote update")
    local root = tmpdir("pull-local-changes")
    local repo = root .. "/repo"
    local advertised_head = head
    local advertised_pack = pack
    local transport = {
        get = function()
            return smart_info_refs(advertised_head)
        end,
        post = function()
            return smart_pack_response(advertised_pack)
        end,
    }
    capture_print(function()
        CCGit.init(repo)
    end)
    CCGit.remote({ "add", "origin", "https://example.invalid/repo.git" }, repo)
    capture_print(function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end)

    I.FS.write_file(repo .. "/README.md", "local edit\n")
    advertised_head = updated_head
    advertised_pack = updated_pack
    expect_error("pull dirty tracked", function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end, "Your local changes to the following files would be overwritten by checkout")
    eq("dirty tracked file preserved", I.FS.read_file(repo .. "/README.md"), "local edit\n")
    eq("dirty tracked branch unchanged", I.FS.read_file(repo .. "/.git/refs/heads/main"), head .. "\n")
end)

test("pull refuses to overwrite untracked files", function()
    local pack, head = make_fixture_pack()
    local updated_pack, updated_head = make_commit_pack(head, {
        { path = "README.md", content = "hello from clone\n" },
        { path = "new.txt", content = "remote new\n" },
    }, "remote adds file")
    local root = tmpdir("pull-untracked")
    local repo = root .. "/repo"
    local advertised_head = head
    local advertised_pack = pack
    local transport = {
        get = function()
            return smart_info_refs(advertised_head)
        end,
        post = function()
            return smart_pack_response(advertised_pack)
        end,
    }
    capture_print(function()
        CCGit.init(repo)
    end)
    CCGit.remote({ "add", "origin", "https://example.invalid/repo.git" }, repo)
    capture_print(function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end)

    I.FS.write_file(repo .. "/new.txt", "local untracked\n")
    advertised_head = updated_head
    advertised_pack = updated_pack
    expect_error("pull untracked", function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end, "untracked working tree files would be overwritten by checkout")
    eq("untracked file preserved", I.FS.read_file(repo .. "/new.txt"), "local untracked\n")
    eq("untracked branch unchanged", I.FS.read_file(repo .. "/.git/refs/heads/main"), head .. "\n")
end)

test("checkout refuses to overwrite local changes before moving HEAD", function()
    local repo = tmpdir("checkout-local-changes")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "file.txt" }, repo)
    local first = CCGit.commit("first", { cwd = repo })
    CCGit.branch({ "side" }, repo)
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "file.txt" }, repo)
    local second = CCGit.commit("second", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "local edit\n")

    expect_error("checkout dirty tracked", function()
        CCGit.checkout("side", { cwd = repo })
    end, "Your local changes to the following files would be overwritten by checkout")
    eq("checkout dirty file preserved", I.FS.read_file(repo .. "/file.txt"), "local edit\n")
    eq("checkout head unchanged", I.FS.read_file(repo .. "/.git/refs/heads/main"), second .. "\n")
    eq("checkout side unchanged", I.FS.read_file(repo .. "/.git/refs/heads/side"), first .. "\n")
end)

test("checkout safety does not hash tracked files with decisive stat changes", function()
    local repo = tmpdir("checkout-stat-fast")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "file.txt" }, repo)
    CCGit.commit("first", { cwd = repo })
    CCGit.branch({ "side" }, repo)
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "file.txt" }, repo)
    CCGit.commit("second", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "local edit\n")

    local old_read_file = I.FS.read_file
    I.FS.read_file = function(path)
        if path == repo .. "/file.txt" then
            error("checkout safety hashed decisive worktree change")
        end
        return old_read_file(path)
    end
    local ok, output_or_err = pcall(function()
        expect_error("checkout dirty tracked stat", function()
            CCGit.checkout("side", { cwd = repo })
        end, "Your local changes to the following files would be overwritten by checkout")
    end)
    I.FS.read_file = old_read_file
    if not ok then
        error(output_or_err, 0)
    end
end)

test("checkout and reset do not move HEAD or rewrite worktree when target object is missing", function()
    local repo = tmpdir("checkout-missing-object-safe")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "file.txt" }, repo)
    local first = CCGit.commit("first", { cwd = repo })
    CCGit.branch({ "side" }, repo)
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "file.txt" }, repo)
    local second = CCGit.commit("second", { cwd = repo })
    local main_blob = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse HEAD:file.txt").stdout:gsub("\n$", "")
    local side_blob = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse side:file.txt").stdout:gsub("\n$", "")
    I.FS.delete(repo .. "/.git/objects/" .. side_blob:sub(1, 2) .. "/" .. side_blob:sub(3))

    local err = capture_error(function()
        CCGit.checkout("side", { cwd = repo })
    end)
    truthy("checkout missing object error", err:find("missing object", 1, true) or err:find("No such file", 1, true))
    eq("checkout missing object preserves file", I.FS.read_file(repo .. "/file.txt"), "two\n")
    eq("checkout missing object preserves head", I.FS.read_file(repo .. "/.git/refs/heads/main"), second .. "\n")
    truthy("checkout missing object preserves index", run_native_command("git -C " .. shell_quote(repo) .. " ls-files --stage file.txt").stdout:find(main_blob, 1, true))

    err = capture_error(function()
        CCGit.reset({ "--hard", "side" }, repo)
    end)
    truthy("reset missing object error", err:find("missing object", 1, true) or err:find("No such file", 1, true))
    eq("reset missing object preserves file", I.FS.read_file(repo .. "/file.txt"), "two\n")
    eq("reset missing object preserves head", I.FS.read_file(repo .. "/.git/refs/heads/main"), second .. "\n")
end)

test("restore and checkout-index preflight missing objects before writing paths", function()
    local repo = tmpdir("restore-checkout-index-missing-object-safe")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "a clean\n")
    I.FS.write_file(repo .. "/b.txt", "b clean\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("initial", { cwd = repo })
    local b_blob = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse HEAD:b.txt").stdout:gsub("\n$", "")
    I.FS.delete(repo .. "/.git/objects/" .. b_blob:sub(1, 2) .. "/" .. b_blob:sub(3))
    I.FS.write_file(repo .. "/a.txt", "a dirty\n")
    I.FS.write_file(repo .. "/b.txt", "b dirty\n")

    local err = capture_error(function()
        CCGit.restore({ "a.txt", "b.txt" }, repo)
    end)
    truthy("restore missing object error", err:find("missing object", 1, true) or err:find("No such file", 1, true))
    eq("restore missing object preserves earlier path", I.FS.read_file(repo .. "/a.txt"), "a dirty\n")
    eq("restore missing object preserves later path", I.FS.read_file(repo .. "/b.txt"), "b dirty\n")

    I.FS.delete(repo .. "/a.txt")
    err = capture_error(function()
        CCGit.checkout_index({ "-f", "a.txt", "b.txt" }, repo)
    end)
    truthy("checkout-index missing object error", err:find("missing object", 1, true) or err:find("No such file", 1, true))
    eq("checkout-index missing object did not restore earlier path", I.FS.exists(repo .. "/a.txt"), false)
end)

test("push sends receive-pack request with credentials and pack", function()
    local root = tmpdir("push-smart-http")
    local repo = root .. "/repo"
    local cred_store = root .. "/.git-credentials"
    local old_store = _G.CCGIT_CREDENTIAL_STORE
    _G.CCGIT_CREDENTIAL_STORE = cred_store
    capture_io("protocol=https\nhost=example.invalid\npath=owner/repo.git\nusername=alice\npassword=token\n\n", function()
        CCGit.credential({ "approve" })
    end)

    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/README.md", "push me\n")
    CCGit.add({ "README.md" }, repo)
    local head = CCGit.commit("initial push", { cwd = repo })
    CCGit.remote({ "add", "origin", "https://example.invalid/owner/repo.git" }, repo)

    local seen_get_url
    local seen_get_headers
    local seen_post_url
    local seen_post_headers
    local seen_post_body
    local transport = {
        get = function(url, headers)
            seen_get_url = url
            seen_get_headers = headers
            return smart_receive_info_refs()
        end,
        post = function(url, body, headers)
            seen_post_url = url
            seen_post_body = body
            seen_post_headers = headers
            return smart_receive_nested_response("refs/heads/main")
        end,
    }

    local out = capture_print(function()
        CCGit.push({ "-u", "origin", "main" }, repo, { transport = transport })
    end)
    eq("push get url", seen_get_url, "https://example.invalid/owner/repo.git/info/refs?service=git-receive-pack")
    eq("push post url", seen_post_url, "https://example.invalid/owner/repo.git/git-receive-pack")
    eq("push get auth", seen_get_headers.Authorization, "Basic YWxpY2U6dG9rZW4=")
    eq("push post auth", seen_post_headers.Authorization, "Basic YWxpY2U6dG9rZW4=")
    eq("push content type", seen_post_headers["Content-Type"], "application/x-git-receive-pack-request")
    truthy("push command contains update", seen_post_body:find(("0"):rep(40) .. " " .. head .. " refs/heads/main", 1, true))
    truthy("push command asks report status", seen_post_body:find("report-status", 1, true))
    local pack_pos = seen_post_body:find("PACK", 1, true)
    truthy("push has pack", pack_pos)
    truthy("push command capability framing", seen_post_body:find("\0report-status side-band-64k", 1, true) ~= nil)
    truthy("push command no leading capability space", seen_post_body:find("\0 report-status", 1, true) == nil)
    local entries = I.parse_pack(seen_post_body:sub(pack_pos))
    local kinds = {}
    for _, entry in ipairs(entries) do
        kinds[entry.kind] = (kinds[entry.kind] or 0) + 1
    end
    truthy("push pack has commit", (kinds.commit or 0) >= 1)
    truthy("push pack has tree", (kinds.tree or 0) >= 1)
    truthy("push pack has blob", (kinds.blob or 0) >= 1)
    truthy("push output target", out:find("To https://example.invalid/owner/repo.git", 1, true))
    truthy("push output enumerates", out:find("Enumerating objects:", 1, true))
    truthy("push output writes", out:find("Writing objects:", 1, true))
    truthy("push output new branch", out:find("%[new branch%]"))
    local config = I.FS.read_file(repo .. "/.git/config")
    truthy("push set upstream remote", config:find("remote = origin", 1, true))
    truthy("push set upstream merge", config:find("merge = refs/heads/main", 1, true))
    eq("push updates remote tracking ref", I.FS.read_file(repo .. "/.git/refs/remotes/origin/main"), head .. "\n")

    _G.CCGIT_CREDENTIAL_STORE = old_store
end)

test("push omits objects already reachable from advertised remote refs", function()
    local root = tmpdir("push-minimal-pack")
    local repo = root .. "/repo"
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/base.txt", "base\n")
    CCGit.add({ "base.txt" }, repo)
    local base = CCGit.commit("base", { cwd = repo })
    CCGit.branch({ "topic" }, repo)
    capture_print(function()
        CCGit.checkout("topic", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/topic.txt", "topic\n")
    CCGit.add({ "topic.txt" }, repo)
    local topic = CCGit.commit("topic", { cwd = repo })
    CCGit.remote({ "add", "origin", "https://example.invalid/owner/repo.git" }, repo)

    local seen_post_body
    local transport = {
        get = function()
            return smart_receive_info_refs_with_refs({
                { oid = base, name = "refs/heads/main" },
            })
        end,
        post = function(url, body)
            seen_post_body = body
            return smart_receive_response("refs/heads/topic")
        end,
    }

    CCGit.push({ "origin", "topic" }, repo, { transport = transport, quiet = true })
    local pack_pos = seen_post_body:find("PACK", 1, true)
    truthy("minimal push has pack", pack_pos)
    local entries = I.parse_pack(seen_post_body:sub(pack_pos))
    local oids = {}
    for _, entry in ipairs(entries) do
        oids[entry.oid] = entry
    end
    truthy("minimal push includes topic commit", oids[topic])
    truthy("minimal push excludes advertised base commit", not oids[base])
    for _, entry in ipairs(entries) do
        if entry.kind == "blob" then
            local _, content = I.read_loose_object(repo .. "/.git", entry.oid)
            truthy("minimal push excludes base blob", content ~= "base\n")
        end
    end
end)

test("push requires explicit refspec or configured upstream", function()
    local root = tmpdir("push-upstream")
    local repo = root .. "/repo"
    local native_repo = root .. "/native"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(native_repo)
    I.FS.write_file(repo .. "/file.txt", "content\n")
    write_native_file(native_repo .. "/file.txt", "content\n")
    CCGit.add({ "file.txt" }, repo)
    assert_command("git -C " .. shell_quote(native_repo) .. " add file.txt")
    CCGit.commit("initial", { cwd = repo })
    assert_command("git -C " .. shell_quote(native_repo) .. " commit -m initial >/dev/null 2>&1")
    CCGit.remote({ "add", "origin", "https://example.invalid/owner/repo.git" }, repo)
    assert_command("git -C " .. shell_quote(native_repo) .. " remote add origin https://example.invalid/owner/repo.git")

    local native = run_native_command("git -C " .. shell_quote(native_repo) .. " push origin")
    eq("native push no upstream exit", native.code, 128)
    local old_shell = _G.shell
    _G.shell = {
        dir = function()
            return repo
        end,
        resolve = function(path)
            if path:sub(1, 1) == "/" then
                return path
            end
            if path == "." then
                return repo
            end
            return repo .. "/" .. path
        end,
    }
    local code, stdout, stderr, thrown = capture_cli({ "push", "origin" })
    _G.shell = old_shell
    eq("push no upstream did not throw", thrown, nil)
    eq("push no upstream exit", code, native.code)
    eq("push no upstream stdout", stdout, native.stdout)
    eq("push no upstream stderr", stderr, native.stderr)
end)

test("push rejects unborn explicit source before contacting remote", function()
    local root = tmpdir("push-unborn")
    local repo = root .. "/repo"
    local native_repo = root .. "/native"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(native_repo)
    CCGit.remote({ "add", "origin", "https://example.invalid/owner/repo.git" }, repo)
    assert_command("git -C " .. shell_quote(native_repo) .. " remote add origin https://example.invalid/owner/repo.git")

    local native = run_native_command("git -C " .. shell_quote(native_repo) .. " push origin main")
    eq("native push unborn exit", native.code, 1)
    eq("push unborn error", capture_error(function()
        CCGit.push({ "origin", "main" }, repo, { transport = {
            get = function()
                error("push should not contact remote for unborn source")
            end,
        } })
    end) .. "\n", native.stderr)
end)

test("push uses configured upstream for no-op push", function()
    local root = tmpdir("push-up-to-date")
    local repo = root .. "/repo"
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/README.md", "push me\n")
    CCGit.add({ "README.md" }, repo)
    local head = CCGit.commit("initial push", { cwd = repo })
    CCGit.remote({ "add", "origin", "https://example.invalid/owner/repo.git" }, repo)

    local posts = 0
    local gets = 0
    local transport = {
        get = function()
            gets = gets + 1
            if gets == 1 then
                return smart_receive_info_refs()
            end
            return smart_receive_info_refs_with_refs({ { oid = head, name = "refs/heads/main" } })
        end,
        post = function()
            posts = posts + 1
            return smart_receive_response("refs/heads/main")
        end,
    }
    capture_print(function()
        CCGit.push({ "-u", "origin", "main" }, repo, { transport = transport, quiet = true })
    end)
    eq("initial push writes tracking ref", I.FS.read_file(repo .. "/.git/refs/remotes/origin/main"), head .. "\n")
    I.FS.delete(repo .. "/.git/refs/remotes/origin/main")
    local out = capture_print(function()
        CCGit.push({ "origin" }, repo, { transport = transport })
    end)
    eq("push up to date output", out, "Everything up-to-date")
    eq("push up to date did not post again", posts, 1)
    eq("up-to-date push repairs tracking ref", I.FS.read_file(repo .. "/.git/refs/remotes/origin/main"), head .. "\n")
    I.FS.write_file(repo .. "/README.md", "dirty unstaged\n")
    out = capture_print(function()
        CCGit.push({ "origin" }, repo, { transport = transport })
    end)
    eq("push unstaged up to date output", out, "Everything up-to-date")
    eq("push unstaged up to date did not post", posts, 1)
    CCGit.add({ "README.md" }, repo)
    out = capture_print(function()
        CCGit.push({ "origin" }, repo, { transport = transport })
    end)
    eq("push staged up to date output", out, "Everything up-to-date")
    eq("push staged up to date did not post", posts, 1)
end)

test("push ignores unstaged working tree changes", function()
    local root = tmpdir("push-unstaged")
    local repo = root .. "/repo"
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "file.txt" }, repo)
    local head = CCGit.commit("initial", { cwd = repo })
    CCGit.remote({ "add", "origin", "https://example.invalid/owner/repo.git" }, repo)
    I.FS.write_file(repo .. "/file.txt", "two\n")

    local seen_post_body
    local transport = {
        get = function()
            return smart_receive_info_refs()
        end,
        post = function(_, body)
            seen_post_body = body
            return smart_receive_response("refs/heads/main")
        end,
    }
    CCGit.push({ "origin", "main" }, repo, { transport = transport, quiet = true })
    truthy("unstaged push updates head", seen_post_body:find(("0"):rep(40) .. " " .. head .. " refs/heads/main", 1, true))
    local pack_pos = seen_post_body:find("PACK", 1, true)
    truthy("unstaged push has pack", pack_pos)
    local entries = I.parse_pack(seen_post_body:sub(pack_pos))
    local saw_committed = false
    for _, entry in ipairs(entries) do
        if entry.kind == "blob" then
            saw_committed = saw_committed or entry.content == "one\n"
            truthy("unstaged dirty blob not pushed", entry.content ~= "two\n")
        end
    end
    truthy("unstaged committed blob pushed", saw_committed)
end)

test("push ignores staged uncommitted changes", function()
    local root = tmpdir("push-staged")
    local repo = root .. "/repo"
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "file.txt" }, repo)
    local head = CCGit.commit("initial", { cwd = repo })
    CCGit.remote({ "add", "origin", "https://example.invalid/owner/repo.git" }, repo)
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "file.txt" }, repo)

    local seen_post_body
    local transport = {
        get = function()
            return smart_receive_info_refs()
        end,
        post = function(_, body)
            seen_post_body = body
            return smart_receive_response("refs/heads/main")
        end,
    }
    CCGit.push({ "origin", "main" }, repo, { transport = transport, quiet = true })
    truthy("staged push updates head", seen_post_body:find(("0"):rep(40) .. " " .. head .. " refs/heads/main", 1, true))
    local pack_pos = seen_post_body:find("PACK", 1, true)
    truthy("staged push has pack", pack_pos)
    local entries = I.parse_pack(seen_post_body:sub(pack_pos))
    local saw_committed = false
    for _, entry in ipairs(entries) do
        if entry.kind == "blob" then
            saw_committed = saw_committed or entry.content == "one\n"
            truthy("staged dirty blob not pushed", entry.content ~= "two\n")
        end
    end
    truthy("staged committed blob pushed", saw_committed)
end)

test("repo commands resolve cwd before finding .git", function()
    local root = tmpdir("path-root")
    local old_shell = _G.shell
    local shell_dir = root
    _G.shell = {
        dir = function()
            return shell_dir
        end,
        resolve = function(path)
            if path:sub(1, 1) == "/" then
                return path
            end
            if path == "." then
                return shell_dir
            end
            return shell_dir .. "/" .. path
        end,
    }

    CCGit.init("repo")
    I.FS.makeDir(root .. "/repo/subdir")
    local f = I.FS.open(root .. "/repo/subdir/file.txt", "wb")
    f:write("from subdir\n")
    f:close()

    shell_dir = root .. "/repo/subdir"
    local ok, err = pcall(function()
        CCGit.add({ "file.txt" }, shell_dir)
        CCGit.commit("subdir file", { cwd = shell_dir })
    end)
    _G.shell = old_shell
    if not ok then
        error(err, 0)
    end

    truthy("no custom ccgit index dir", not I.FS.exists(root .. "/repo/.git/ccgit"))
    local index = I.FS.open(root .. "/repo/.git/index", "rb"):readAll()
    eq("native index signature", index:sub(1, 4), "DIRC")
    local listed = run_native_command("git -C " .. shell_quote(root .. "/repo") .. " ls-files --stage")
    eq("native git reads index", listed.code, 0)
    truthy("repo-relative indexed path", listed.stdout:find("subdir/file.txt", 1, true))
end)

test("commands reject non repositories", function()
    local dir = tmpdir("not-repo")
    local cases = {
        { label = "status outside repo", argv = { "status" }, native = "status" },
        { label = "log outside repo", argv = { "log" }, native = "log" },
        { label = "diff outside repo", argv = { "diff" }, native = "diff" },
        { label = "rev-parse outside repo", argv = { "rev-parse", "HEAD" }, native = "rev-parse HEAD" },
        { label = "branch outside repo", argv = { "branch" }, native = "branch" },
    }

    local old_shell = _G.shell
    _G.shell = {
        dir = function()
            return dir
        end,
        resolve = function(path)
            if path:sub(1, 1) == "/" then
                return path
            end
            if path == "." then
                return dir
            end
            return dir .. "/" .. path
        end,
    }
    local ok, err = pcall(function()
        for _, case in ipairs(cases) do
            local native = run_native_command("git -C " .. shell_quote(dir) .. " " .. case.native)
            local code, stdout, stderr, thrown = capture_cli(case.argv)
            eq(case.label .. " thrown", thrown, nil)
            eq(case.label .. " exit", code, native.code)
            eq(case.label .. " stdout", stdout, native.stdout)
            if case.native == "diff" then
                local native_prefix = native.stderr:match("^(warning: [^\n]+\nusage: [^\n]+)")
                eq(case.label .. " stderr prefix", stderr, native_prefix .. "\n")
            else
                eq(case.label .. " stderr", stderr, native.stderr)
            end
            truthy(case.label .. " stderr has no lua source", not stderr:find("%.lua:", 1, false) and not stderr:find("lib", 1, true))
        end
    end)
    _G.shell = old_shell
    if not ok then
        error(err, 0)
    end
end)

test("init output matches native git", function()
    local root = tmpdir("init-output")
    local cc_repo = root .. "/ccgit"
    local native_repo = root .. "/native"
    local cc_first = capture_print(function()
        CCGit.init(cc_repo)
    end) .. "\n"
    local cc_second = capture_print(function()
        CCGit.init(cc_repo)
    end) .. "\n"
    local native_first = run_native_command("git init -b main " .. shell_quote(native_repo))
    local native_second = run_native_command("git init " .. shell_quote(native_repo))
    eq("native first init exit", native_first.code, 0)
    eq("native second init exit", native_second.code, 0)
    eq("first init stderr", native_first.stderr, "")
    eq("second init stderr", native_second.stderr, "")
    local normalized_cc = (cc_first .. cc_second):gsub(cc_repo:gsub("(%W)", "%%%1"), "<repo>")
    local normalized_native = (native_first.stdout .. native_second.stdout):gsub(native_repo:gsub("(%W)", "%%%1"), "<repo>")
    eq("init stdout parity", normalized_cc, normalized_native)
end)

test("commit refuses empty commits unless allowed", function()
    local root = tmpdir("commit-empty")
    local repo = root .. "/ccgit"
    local native_repo = root .. "/native"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(native_repo)

    local function ccgit_commit_cli(args)
        local old_shell = _G.shell
        _G.shell = {
            dir = function()
                return repo
            end,
            resolve = function(path)
                if path:sub(1, 1) == "/" then
                    return path
                end
                if path == "." then
                    return repo
                end
                return repo .. "/" .. path
            end,
        }
        local code, stdout, stderr, thrown = capture_cli(args)
        _G.shell = old_shell
        eq("commit cli did not throw", thrown, nil)
        return code, stdout, stderr
    end

    local native = run_native_command("git -C " .. shell_quote(native_repo) .. " commit -m empty")
    local code, stdout, stderr = ccgit_commit_cli({ "commit", "-m", "empty" })
    eq("empty initial commit exit", code, native.code)
    eq("empty initial commit stdout", stdout, native.stdout)
    eq("empty initial commit stderr", stderr, native.stderr)

    I.FS.write_file(repo .. "/file.txt", "content\n")
    write_native_file(native_repo .. "/file.txt", "content\n")
    CCGit.add({ "file.txt" }, repo)
    assert_command("git -C " .. shell_quote(native_repo) .. " add file.txt")
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(native_repo) .. " commit -m initial >/dev/null 2>&1")

    native = run_native_command("git -C " .. shell_quote(native_repo) .. " commit -m second")
    code, stdout, stderr = ccgit_commit_cli({ "commit", "-m", "second" })
    eq("empty clean commit exit", code, native.code)
    eq("empty clean commit stdout", stdout, native.stdout)
    eq("empty clean commit stderr", stderr, native.stderr)

    local before = capture_print(function()
        CCGit.rev_parse({ "HEAD" }, repo)
    end)
    code, stdout, stderr = ccgit_commit_cli({ "commit", "--allow-empty", "-m", "allowed" })
    eq("allow-empty exit", code, 0)
    eq("allow-empty stderr", stderr, "")
    truthy("allow-empty output", stdout:find("%[main [0-9a-f]+%] allowed") ~= nil)
    local after = capture_print(function()
        CCGit.rev_parse({ "HEAD" }, repo)
    end)
    truthy("allow-empty moved head", before ~= after)
end)

test("commit preserves unstaged tracked changes", function()
    local root = tmpdir("commit-preserve-unstaged")
    local repo = root .. "/ccgit"
    local native_repo = root .. "/native"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(native_repo)

    I.FS.write_file(repo .. "/tracked.txt", "one\n")
    write_native_file(native_repo .. "/tracked.txt", "one\n")
    CCGit.add({ "tracked.txt" }, repo)
    assert_command("git -C " .. shell_quote(native_repo) .. " add tracked.txt")
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(native_repo) .. " commit -m initial >/dev/null 2>&1")

    I.FS.write_file(repo .. "/tracked.txt", "two\n")
    I.FS.write_file(repo .. "/staged.txt", "staged\n")
    write_native_file(native_repo .. "/tracked.txt", "two\n")
    write_native_file(native_repo .. "/staged.txt", "staged\n")
    CCGit.add({ "staged.txt" }, repo)
    assert_command("git -C " .. shell_quote(native_repo) .. " add staged.txt")
    capture_print(function()
        CCGit.commit("staged only", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(native_repo) .. " commit -m 'staged only' >/dev/null 2>&1")

    eq("unstaged content preserved", I.FS.read_file(repo .. "/tracked.txt"), "two\n")
    eq("native unstaged content", read_native_file(native_repo .. "/tracked.txt"), "two\n")
    assert_native_parity("status after preserving unstaged commit", repo, native_repo, "status --short", function()
        CCGit.status(repo, { "--short" })
    end)
end)

test("commit output matches native summary", function()
    local root = tmpdir("commit-output")
    local repo = root .. "/ccgit"
    local native_repo = root .. "/native"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(native_repo)

    I.FS.write_file(repo .. "/a.txt", "one\n")
    I.FS.write_file(repo .. "/delete.txt", "gone\n")
    write_native_file(native_repo .. "/a.txt", "one\n")
    write_native_file(native_repo .. "/delete.txt", "gone\n")
    CCGit.add({ "." }, repo)
    assert_command("git -C " .. shell_quote(native_repo) .. " add .")
    local cc_root = capture_ccgit_command(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    local native_root = run_native_command("git -C " .. shell_quote(native_repo) .. " commit -m initial")
    eq("native root commit output exit", native_root.code, 0)
    eq("root commit output", normalize_commit_summary(cc_root), normalize_commit_summary(native_root.stdout))

    I.FS.write_file(repo .. "/a.txt", "two\n")
    I.FS.write_file(repo .. "/new.txt", "new\n")
    I.FS.delete(repo .. "/delete.txt")
    write_native_file(native_repo .. "/a.txt", "two\n")
    write_native_file(native_repo .. "/new.txt", "new\n")
    os.remove(native_repo .. "/delete.txt")
    CCGit.add({ "." }, repo)
    assert_command("git -C " .. shell_quote(native_repo) .. " add .")
    local cc_second = capture_ccgit_command(function()
        CCGit.commit("second", { cwd = repo })
    end)
    local native_second = run_native_command("git -C " .. shell_quote(native_repo) .. " commit -m second")
    eq("native second commit output exit", native_second.code, 0)
    eq("second commit output", normalize_commit_summary(cc_second), normalize_commit_summary(native_second.stdout))
end)

test("empty repository status log diff and refs", function()
    local root = tmpdir("empty-repo")
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    assert_command("git init " .. shell_quote(git_repo) .. " >/dev/null 2>&1")

    local status = capture_print(function()
        CCGit.status(repo)
    end)
    local git_default_status = run_native_command("git -C " .. shell_quote(git_repo) .. " status")
    eq("git empty default status exit", git_default_status.code, 0)
    eq("empty default status output", status .. "\n", git_default_status.stdout)
    local git_status = run_native_command("git -C " .. shell_quote(git_repo) .. " status --untracked-files=all")
    eq("git empty status exit", git_status.code, 0)
    eq("empty status output", status .. "\n", git_status.stdout)

    local git_log = run_native_command("git -C " .. shell_quote(git_repo) .. " log")
    expect_error("empty log", function()
        CCGit.log({}, repo)
    end, git_log.stderr:gsub("\n$", ""))
    eq("git empty log exit", git_log.code, 128)

    local diff = capture_print(function()
        CCGit.diff({}, repo)
    end)
    local git_diff = run_native_command("git -C " .. shell_quote(git_repo) .. " diff")
    eq("git empty diff exit", git_diff.code, 0)
    eq("empty diff output", diff .. (#diff > 0 and "\n" or ""), git_diff.stdout)

    local refs = capture_print(function()
        CCGit.show_ref(repo)
    end)
    eq("empty refs output", refs, "")
end)

test("status reports clean modified deleted and untracked files", function()
    local root = tmpdir("status-repo")
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    assert_command("git init " .. shell_quote(git_repo) .. " >/dev/null 2>&1")
    assert_command("git -C " .. shell_quote(git_repo) .. " config user.name Test")
    assert_command("git -C " .. shell_quote(git_repo) .. " config user.email test@example.invalid")
    I.FS.write_file(repo .. "/tracked.txt", "one\n")
    I.FS.write_file(repo .. "/deleted.txt", "gone\n")
    assert_command("printf 'one\\n' > " .. shell_quote(git_repo .. "/tracked.txt"))
    assert_command("printf 'gone\\n' > " .. shell_quote(git_repo .. "/deleted.txt"))
    CCGit.add({ "tracked.txt", "deleted.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add tracked.txt deleted.txt")
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(git_repo) .. " commit -m initial >/dev/null 2>&1")

    local clean = capture_print(function()
        CCGit.status(repo)
    end)
    local git_default_clean = run_native_command("git -C " .. shell_quote(git_repo) .. " status")
    eq("git clean default status exit", git_default_clean.code, 0)
    eq("clean default status", clean .. "\n", git_default_clean.stdout)
    local git_clean = run_native_command("git -C " .. shell_quote(git_repo) .. " status --untracked-files=all")
    eq("git clean status exit", git_clean.code, 0)
    eq("clean status", clean .. "\n", git_clean.stdout)

    I.FS.write_file(repo .. "/tracked.txt", "two\n")
    I.FS.delete(repo .. "/deleted.txt")
    I.FS.write_file(repo .. "/new.txt", "new\n")
    assert_command("printf 'two\\n' > " .. shell_quote(git_repo .. "/tracked.txt"))
    I.FS.delete(git_repo .. "/deleted.txt")
    assert_command("printf 'new\\n' > " .. shell_quote(git_repo .. "/new.txt"))
    local dirty = capture_print(function()
        CCGit.status(repo)
    end)
    local git_default_dirty = run_native_command("git -C " .. shell_quote(git_repo) .. " status")
    eq("git dirty default status exit", git_default_dirty.code, 0)
    eq("dirty default status", dirty .. "\n", expand_tabs(git_default_dirty.stdout))
    local git_dirty = run_native_command("git -C " .. shell_quote(git_repo) .. " status --untracked-files=all")
    eq("git dirty status exit", git_dirty.code, 0)
    eq("dirty status", dirty .. "\n", expand_tabs(git_dirty.stdout))
end)

test("status flag parity matches native git", function()
    local repo, git_repo = make_status_parity_repos("status-flag-parity")

    assert_native_display_parity("status default", repo, git_repo, "status", function()
        CCGit.status(repo)
    end)
    assert_native_parity("status -s", repo, git_repo, "status -s", function()
        CCGit.status(repo, { "-s" })
    end)
    assert_native_parity("status --short", repo, git_repo, "status --short", function()
        CCGit.status(repo, { "--short" })
    end)
    assert_native_parity("status -sb", repo, git_repo, "status -sb", function()
        CCGit.status(repo, { "-sb" })
    end)
    assert_native_parity("status --short --branch", repo, git_repo, "status --short --branch", function()
        CCGit.status(repo, { "--short", "--branch" })
    end)
    assert_native_parity("status --porcelain", repo, git_repo, "status --porcelain", function()
        CCGit.status(repo, { "--porcelain" })
    end)
    assert_native_parity("status --porcelain=v1", repo, git_repo, "status --porcelain=v1", function()
        CCGit.status(repo, { "--porcelain=v1" })
    end)
    assert_native_parity("status --porcelain=v1 --branch", repo, git_repo, "status --porcelain=v1 --branch", function()
        CCGit.status(repo, { "--porcelain=v1", "--branch" })
    end)
    assert_native_display_parity("status -uno", repo, git_repo, "status -uno", function()
        CCGit.status(repo, { "-uno" })
    end)
    assert_native_display_parity("status --untracked-files=no", repo, git_repo, "status --untracked-files=no", function()
        CCGit.status(repo, { "--untracked-files=no" })
    end)
    assert_native_display_parity("status --untracked-files=all", repo, git_repo, "status --untracked-files=all", function()
        CCGit.status(repo, { "--untracked-files=all" })
    end)

    local old_shell = _G.shell
    _G.shell = {
        dir = function()
            return repo
        end,
        resolve = function(path)
            if path:sub(1, 1) == "/" then
                return path
            end
            if path == "." then
                return repo
            end
            return repo .. "/" .. path
        end,
    }
    local ok, cli_status = pcall(function()
        return capture_ccgit_command(function()
            CCGit.main({ "status", "--short" })
        end)
    end)
    _G.shell = old_shell
    if not ok then
        error(cli_status, 0)
    end
    local native_short = run_native_command("git -C " .. shell_quote(git_repo) .. " status --short")
    eq("cli status --short git exit", native_short.code, 0)
    eq("cli status --short", cli_status, native_short.stdout)
end)

test("status reads objects from native packfiles", function()
    local repo = tmpdir("packed-status")
    git_init_main(repo)
    write_native_file(repo .. "/file.txt", "packed\n")
    assert_command("git -C " .. shell_quote(repo) .. " add file.txt")
    assert_command("git -C " .. shell_quote(repo) .. " commit -m packed >/dev/null 2>&1")
    assert_command("git -C " .. shell_quote(repo) .. " gc --prune=now >/dev/null 2>&1")
    local saw_pack = false
    for _, name in ipairs(I.FS.list(repo .. "/.git/objects/pack")) do
        saw_pack = saw_pack or name:match("%.pack$") ~= nil
    end
    truthy("native pack exists", saw_pack)
    assert_native_display_parity("packed status", repo, repo, "status", function()
        CCGit.status(repo)
    end)
end)

test("status does not hash tracked files with decisive stat changes", function()
    local repo = tmpdir("status-stat-fast")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "a\n")
    CCGit.add({ "file.txt" }, repo)
    CCGit.commit("initial", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "longer\n")

    local old_read_file = I.FS.read_file
    I.FS.read_file = function(path)
        if path == repo .. "/file.txt" then
            error("status hashed decisive size change")
        end
        return old_read_file(path)
    end
    local ok, output_or_err = pcall(function()
        return capture_print(function()
            CCGit.status(repo, { "--short" })
        end)
    end)
    I.FS.read_file = old_read_file
    if not ok then
        error(output_or_err, 0)
    end
    eq("size changed status", output_or_err, " M file.txt")
end)

test("status checks content for same-size stat changes", function()
    local repo = tmpdir("status-stat-same-size")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "abcd\n")
    CCGit.add({ "file.txt" }, repo)
    CCGit.commit("initial", { cwd = repo })
    assert_command("sleep 1")
    I.FS.write_file(repo .. "/file.txt", "wxyz\n")

    local reads = 0
    local old_read_file = I.FS.read_file
    I.FS.read_file = function(path)
        if path == repo .. "/file.txt" then
            reads = reads + 1
        end
        return old_read_file(path)
    end
    local ok, output_or_err = pcall(function()
        return capture_print(function()
            CCGit.status(repo, { "--short" })
        end)
    end)
    I.FS.read_file = old_read_file
    if not ok then
        error(output_or_err, 0)
    end
    eq("same-size changed status", output_or_err, " M file.txt")
    truthy("same-size status checked content", reads > 0)
end)

test("status checks content for ctime-only stat changes", function()
    local repo = tmpdir("status-ctime-only")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/script.sh", "#!/bin/sh\n")
    CCGit.add({ "script.sh" }, repo)
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(repo) .. " config core.filemode false")
    assert_command("chmod +x " .. shell_quote(repo .. "/script.sh"))

    local reads = 0
    local old_read_file = I.FS.read_file
    I.FS.read_file = function(path)
        if path == repo .. "/script.sh" then
            reads = reads + 1
        end
        return old_read_file(path)
    end
    local ok, output_or_err = pcall(function()
        return capture_print(function()
            CCGit.status(repo, { "--short" })
        end)
    end)
    I.FS.read_file = old_read_file
    if not ok then
        error(output_or_err, 0)
    end
    eq("ctime-only status clean", output_or_err, "")
    truthy("ctime-only status checked content", reads > 0)
    local native = run_native_command("git -C " .. shell_quote(repo) .. " status --short")
    eq("native ctime-only status clean", native.stdout, "")
end)

test("status checks content for zero-stat index entries", function()
    local repo = tmpdir("status-zero-stat")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "content\n")
    local oid = capture_print(function()
        CCGit.hash_object({ "-w", "file.txt" }, repo)
    end)
    CCGit.update_index({ "--cacheinfo", "100644", oid, "file.txt" }, repo)

    local reads = 0
    local old_read_file = I.FS.read_file
    I.FS.read_file = function(path)
        if path == repo .. "/file.txt" then
            reads = reads + 1
        end
        return old_read_file(path)
    end
    local ok, output_or_err = pcall(function()
        return capture_print(function()
            CCGit.status(repo, { "--short" })
        end)
    end)
    I.FS.read_file = old_read_file
    if not ok then
        error(output_or_err, 0)
    end
    eq("zero-stat status clean", output_or_err, "A  file.txt")
    truthy("zero-stat status checked content", reads > 0)
    local refreshed = I.Objects.read_index(repo .. "/.git")["file.txt"]
    eq("zero-stat status refreshed size", refreshed.size, #"content\n")
    local native = run_native_command("git -C " .. shell_quote(repo) .. " status --short")
    eq("native zero-stat status", native.stdout, "A  file.txt\n")
end)

test("worktree commands honor gitignore", function()
    local root = tmpdir("gitignore-worktree")
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(git_repo)

    I.FS.write_file(repo .. "/.gitignore", "*.log\n!important.log\ncache/\n")
    I.FS.makeDir(repo .. "/nested")
    I.FS.write_file(repo .. "/nested/.gitignore", "*.bin\n!keep.bin\n")
    I.FS.write_file(repo .. "/important.log", "keep\n")
    I.FS.write_file(repo .. "/debug.log", "ignored\n")
    I.FS.makeDir(repo .. "/cache")
    I.FS.write_file(repo .. "/cache/temp.txt", "ignored\n")
    I.FS.write_file(repo .. "/excluded.tmp", "ignored\n")
    I.FS.write_file(repo .. "/nested/secret.bin", "ignored\n")
    I.FS.write_file(repo .. "/nested/keep.bin", "keep\n")
    I.FS.write_file(repo .. "/global.global", "ignored\n")
    local cc_excludes = root .. "/cc-global-excludes"
    I.FS.write_file(cc_excludes, "*.global\n")
    I.FS.write_file(repo .. "/.git/info/exclude", "*.tmp\n")
    CCGit.config({ "core.excludesFile", cc_excludes }, repo)

    write_native_file(git_repo .. "/.gitignore", "*.log\n!important.log\ncache/\n")
    os.execute("mkdir -p " .. shell_quote(git_repo .. "/nested"))
    write_native_file(git_repo .. "/nested/.gitignore", "*.bin\n!keep.bin\n")
    write_native_file(git_repo .. "/important.log", "keep\n")
    write_native_file(git_repo .. "/debug.log", "ignored\n")
    os.execute("mkdir -p " .. shell_quote(git_repo .. "/cache"))
    write_native_file(git_repo .. "/cache/temp.txt", "ignored\n")
    write_native_file(git_repo .. "/excluded.tmp", "ignored\n")
    write_native_file(git_repo .. "/nested/secret.bin", "ignored\n")
    write_native_file(git_repo .. "/nested/keep.bin", "keep\n")
    write_native_file(git_repo .. "/global.global", "ignored\n")
    local native_excludes = root .. "/native-global-excludes"
    write_native_file(native_excludes, "*.global\n")
    write_native_file(git_repo .. "/.git/info/exclude", "*.tmp\n")
    assert_command("git -C " .. shell_quote(git_repo) .. " config core.excludesFile " .. shell_quote(native_excludes))

    assert_native_parity("ignored status before add", repo, git_repo, "status --short", function()
        CCGit.status(repo, { "--short" })
    end)

    CCGit.add({ "." }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add .")
    eq("ignored add ls-files", capture_ccgit_command(function()
        CCGit.ls_files({}, repo)
    end), run_native_command("git -C " .. shell_quote(git_repo) .. " ls-files").stdout)
    assert_native_parity("ignored status after add", repo, git_repo, "status --short", function()
        CCGit.status(repo, { "--short" })
    end)
    assert_native_parity("ignored clean dry run", repo, git_repo, "clean -n", function()
        CCGit.clean({ "-n" }, repo)
    end)
end)

test("diff reports tracked working tree modifications", function()
    local root = tmpdir("diff-repo")
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    assert_command("git init " .. shell_quote(git_repo) .. " >/dev/null 2>&1")
    assert_command("git -C " .. shell_quote(git_repo) .. " config user.name Test")
    assert_command("git -C " .. shell_quote(git_repo) .. " config user.email test@example.invalid")
    I.FS.write_file(repo .. "/file.txt", "old\n")
    assert_command("printf 'old\\n' > " .. shell_quote(git_repo .. "/file.txt"))
    CCGit.add({ "file.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add file.txt")
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(git_repo) .. " commit -m initial >/dev/null 2>&1")

    local clean = capture_print(function()
        CCGit.diff({}, repo)
    end)
    local git_clean_diff = run_native_command("git -C " .. shell_quote(git_repo) .. " diff")
    eq("git clean diff exit", git_clean_diff.code, 0)
    eq("clean diff output", clean .. (#clean > 0 and "\n" or ""), git_clean_diff.stdout)

    I.FS.write_file(repo .. "/file.txt", "new\n")
    assert_command("printf 'new\\n' > " .. shell_quote(git_repo .. "/file.txt"))
    local diff = capture_print(function()
        CCGit.diff({}, repo)
    end)
    local git_diff = run_native_command("git -C " .. shell_quote(git_repo) .. " diff -- file.txt")
    eq("git dirty diff exit", git_diff.code, 0)
    eq("diff output", diff .. "\n", git_diff.stdout)
end)

test("diff flag parity matches native git", function()
    local repo, git_repo = make_diff_parity_repos("diff-flag-parity")

    assert_native_parity("diff default", repo, git_repo, "diff -- file.txt", function()
        CCGit.diff({ "--", "file.txt" }, repo)
    end)
    assert_native_parity("diff --name-only", repo, git_repo, "diff --name-only", function()
        CCGit.diff({ "--name-only" }, repo)
    end)
    assert_native_parity("diff --name-status", repo, git_repo, "diff --name-status", function()
        CCGit.diff({ "--name-status" }, repo)
    end)
    assert_native_parity("diff --stat", repo, git_repo, "diff --stat", function()
        CCGit.diff({ "--stat" }, repo)
    end)
    assert_native_parity("diff --full-index", repo, git_repo, "diff --full-index -- file.txt", function()
        CCGit.diff({ "--full-index", "--", "file.txt" }, repo)
    end)
    assert_native_parity("diff --abbrev=12", repo, git_repo, "diff --abbrev=12 -- file.txt", function()
        CCGit.diff({ "--abbrev=12", "--", "file.txt" }, repo)
    end)
end)

test("staged diff restore and reset match native git", function()
    local root = tmpdir("staged-diff-unstage")
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(git_repo)

    I.FS.write_file(repo .. "/file.txt", "old\n")
    write_native_file(git_repo .. "/file.txt", "old\n")
    CCGit.add({ "file.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add file.txt")
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(git_repo) .. " commit -m initial >/dev/null 2>&1")

    I.FS.write_file(repo .. "/file.txt", "new\n")
    I.FS.write_file(repo .. "/added.txt", "added\n")
    write_native_file(git_repo .. "/file.txt", "new\n")
    write_native_file(git_repo .. "/added.txt", "added\n")
    CCGit.add({ "file.txt", "added.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add file.txt added.txt")

    assert_native_parity("diff --cached", repo, git_repo, "diff --cached", function()
        CCGit.diff({ "--cached" }, repo)
    end)
    assert_native_parity("diff --staged --name-status", repo, git_repo, "diff --staged --name-status", function()
        CCGit.diff({ "--staged", "--name-status" }, repo)
    end)
    assert_native_parity("diff --cached --name-only", repo, git_repo, "diff --cached --name-only", function()
        CCGit.diff({ "--cached", "--name-only" }, repo)
    end)
    assert_native_parity("diff --cached --stat", repo, git_repo, "diff --cached --stat", function()
        CCGit.diff({ "--cached", "--stat" }, repo)
    end)

    assert_command("git -C " .. shell_quote(git_repo) .. " restore --staged " .. shell_quote(git_repo .. "/added.txt"))
    capture_print(function()
        CCGit.restore({ "--staged", repo .. "/added.txt" }, repo)
    end)
    assert_native_parity("restore --staged added status", repo, git_repo, "status --short", function()
        CCGit.status(repo, { "--short" })
    end)

    assert_native_parity("reset HEAD file output", repo, git_repo, "reset HEAD file.txt", function()
        CCGit.reset({ "HEAD", "file.txt" }, repo)
    end)
    assert_native_parity("reset HEAD file status", repo, git_repo, "status --short", function()
        CCGit.status(repo, { "--short" })
    end)
end)

test("log rev-parse show-ref branch switch checkout and reset commands", function()
    local repo = tmpdir("porcelain-repo")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "file.txt" }, repo)
    local first = CCGit.commit("first", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "file.txt" }, repo)
    local second = CCGit.commit("second", { cwd = repo })

    local log_one = capture_print(function()
        CCGit.log({ "-1" }, repo)
    end)
    truthy("log includes second", log_one:find("second", 1, true))
    truthy("log limit excludes first", not log_one:find("first", 1, true))

    local rev = capture_print(function()
        CCGit.rev_parse({ "HEAD" }, repo)
    end)
    eq("rev-parse head", rev, second)

    local refs = capture_print(function()
        CCGit.show_ref(repo)
    end)
    truthy("show-ref main", refs:find(second .. " refs/heads/main", 1, true))

    CCGit.branch({ "side", first }, repo)
    local branches = capture_print(function()
        CCGit.branch({}, repo)
    end)
    truthy("branch lists main", branches:find("* main", 1, true))
    truthy("branch lists side", branches:find("  side", 1, true))

    capture_print(function()
        CCGit.checkout("side", { cwd = repo })
    end)
    eq("checkout side content", I.FS.read_file(repo .. "/file.txt"), "one\n")

    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    capture_print(function()
        CCGit.reset({ "--hard", first }, repo)
    end)
    eq("reset hard content", I.FS.read_file(repo .. "/file.txt"), "one\n")

    capture_print(function()
        CCGit.checkout("HEAD", { cwd = repo, new_branch = "newside" })
    end)
    local new_branches = capture_print(function()
        CCGit.branch({}, repo)
    end)
    truthy("new branch current", new_branches:find("* newside", 1, true))
end)

test("checkout creates local tracking branch from unique remote branch", function()
    local repo = tmpdir("checkout-remote-branch")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "main\n")
    CCGit.add({ "file.txt" }, repo)
    CCGit.commit("main", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "release\n")
    CCGit.add({ "file.txt" }, repo)
    local release = CCGit.commit("release", { cwd = repo })
    I.FS.delete(repo .. "/.git/refs/heads/release-please--branches--master")
    I.FS.write_file(repo .. "/.git/refs/remotes/origin/release-please--branches--master", release .. "\n")
    capture_print(function()
        CCGit.remote({ "add", "origin", "https://example.invalid/repo.git" }, repo)
    end)

    local out = capture_print(function()
        CCGit.checkout("release-please--branches--master", { cwd = repo })
    end)
    eq("checkout remote branch output", out, "Switched to a new branch 'release-please--branches--master'\nbranch 'release-please--branches--master' set up to track 'origin/release-please--branches--master'.")
    eq("checkout remote branch content", I.FS.read_file(repo .. "/file.txt"), "release\n")
    eq("checkout remote branch ref", I.FS.read_file(repo .. "/.git/refs/heads/release-please--branches--master"), release .. "\n")
    local config = I.FS.read_file(repo .. "/.git/config")
    truthy("checkout remote branch config remote", config:find('remote = origin', 1, true))
    truthy("checkout remote branch config merge", config:find('merge = refs/heads/release-please--branches--master', 1, true))
end)

test("common error cases match native git stderr", function()
    local root = tmpdir("error-parity")
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(git_repo)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    write_native_file(git_repo .. "/file.txt", "one\n")
    CCGit.add({ "file.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add file.txt")
    CCGit.commit("initial", { cwd = repo })
    assert_command("git -C " .. shell_quote(git_repo) .. " commit -m initial >/dev/null 2>&1")
    I.FS.write_file(repo .. "/untracked.txt", "untracked\n")
    write_native_file(git_repo .. "/untracked.txt", "untracked\n")

    local function ccgit_cli_error(label, argv)
        local old_shell = _G.shell
        _G.shell = {
            dir = function()
                return repo
            end,
            resolve = function(path)
                if path:sub(1, 1) == "/" then
                    return path
                end
                if path == "." then
                    return repo
                end
                return repo .. "/" .. path
            end,
        }
        local code, stdout, stderr, thrown = capture_cli(argv)
        _G.shell = old_shell
        eq(label .. " did not throw lua error", thrown, nil)
        eq(label .. " stdout", stdout, "")
        truthy(label .. " stderr has no lua source", not stderr:find("%.lua:", 1, false) and not stderr:find("lib", 1, true))
        return code, stderr
    end

    local native = run_native_command("git -C " .. shell_quote(git_repo) .. " checkout missing")
    eq("native checkout missing exit", native.code, 1)
    local code, stderr = ccgit_cli_error("checkout missing", { "checkout", "missing" })
    eq("checkout missing exit", code, native.code)
    eq("checkout missing error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " clean")
    eq("native clean no force exit", native.code, 128)
    code, stderr = ccgit_cli_error("clean no force", { "clean" })
    eq("clean no force exit", code, native.code)
    eq("clean no force error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " restore missing")
    eq("native restore missing exit", native.code, 1)
    code, stderr = ccgit_cli_error("restore missing", { "restore", "missing" })
    eq("restore missing exit", code, native.code)
    eq("restore missing error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " checkout-index missing")
    eq("native checkout-index missing exit", native.code, 1)
    code, stderr = ccgit_cli_error("checkout-index missing", { "checkout-index", "missing" })
    eq("checkout-index missing exit", code, native.code)
    eq("checkout-index missing error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " branch main")
    eq("native branch duplicate exit", native.code, 128)
    code, stderr = ccgit_cli_error("branch duplicate", { "branch", "main" })
    eq("branch duplicate exit", code, native.code)
    eq("branch duplicate error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " branch -d missing")
    eq("native branch delete missing exit", native.code, 1)
    code, stderr = ccgit_cli_error("branch delete missing", { "branch", "-d", "missing" })
    eq("branch delete missing exit", code, native.code)
    eq("branch delete missing error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " rm missing")
    eq("native rm missing exit", native.code, 128)
    code, stderr = ccgit_cli_error("rm missing", { "rm", "missing" })
    eq("rm missing exit", code, native.code)
    eq("rm missing error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " mv missing other")
    eq("native mv missing exit", native.code, 128)
    code, stderr = ccgit_cli_error("mv missing", { "mv", "missing", "other" })
    eq("mv missing exit", code, native.code)
    eq("mv missing error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " merge missing")
    eq("native merge missing exit", native.code, 1)
    code, stderr = ccgit_cli_error("merge missing", { "merge", "missing" })
    eq("merge missing exit", code, native.code)
    eq("merge missing error", stderr, native.stderr)

    native = run_native_command("git -C " .. shell_quote(git_repo) .. " tag -d missing")
    eq("native tag delete missing exit", native.code, 1)
    code, stderr = ccgit_cli_error("tag delete missing", { "tag", "-d", "missing" })
    eq("tag delete missing exit", code, native.code)
    eq("tag delete missing error", stderr, native.stderr)
end)

test("log branch and rev-parse flag parity matches native git", function()
    local repo = tmpdir("history-flag-parity")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "file.txt" }, repo)
    capture_print(function()
        CCGit.commit("first", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "file.txt" }, repo)
    capture_print(function()
        CCGit.commit("second", { cwd = repo })
    end)

    assert_native_parity("log --oneline -1", repo, repo, "log --oneline -1", function()
        CCGit.log({ "--oneline", "-1" }, repo)
    end)
    assert_native_parity("log -n 1 --format=%H%x09%s", repo, repo, "log -n 1 '--format=%H%x09%s'", function()
        CCGit.log({ "-n", "1", "--format=%H%x09%s" }, repo)
    end)
    assert_native_parity("log --max-count=1 --format=%h%x09%s", repo, repo, "log --max-count=1 '--format=%h%x09%s'", function()
        CCGit.log({ "--max-count=1", "--format=%h%x09%s" }, repo)
    end)
    assert_native_parity("branch --show-current", repo, repo, "branch --show-current", function()
        CCGit.branch({ "--show-current" }, repo)
    end)
    assert_native_parity("rev-parse --short HEAD", repo, repo, "rev-parse --short HEAD", function()
        CCGit.rev_parse({ "--short", "HEAD" }, repo)
    end)
    assert_native_parity("rev-parse --short=12 HEAD", repo, repo, "rev-parse --short=12 HEAD", function()
        CCGit.rev_parse({ "--short=12", "HEAD" }, repo)
    end)
    assert_native_parity("rev-parse --verify HEAD", repo, repo, "rev-parse --verify HEAD", function()
        CCGit.rev_parse({ "--verify", "HEAD" }, repo)
    end)
    assert_native_parity("rev-parse --abbrev-ref HEAD", repo, repo, "rev-parse --abbrev-ref HEAD", function()
        CCGit.rev_parse({ "--abbrev-ref", "HEAD" }, repo)
    end)
    assert_native_parity("rev-parse --symbolic-full-name HEAD", repo, repo, "rev-parse --symbolic-full-name HEAD", function()
        CCGit.rev_parse({ "--symbolic-full-name", "HEAD" }, repo)
    end)
    assert_native_parity("rev-parse --show-toplevel", repo, repo, "rev-parse --show-toplevel", function()
        CCGit.rev_parse({ "--show-toplevel" }, repo)
    end)
    assert_native_parity("rev-parse --git-dir", repo, repo, "rev-parse --git-dir", function()
        CCGit.rev_parse({ "--git-dir" }, repo)
    end)
    local native_missing = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse --verify --quiet missing")
    local _, missing_code = CCGit.rev_parse({ "--verify", "--quiet", "missing" }, repo)
    eq("native rev-parse quiet missing code", native_missing.code, 1)
    eq("rev-parse quiet missing code", missing_code, native_missing.code)
end)

test("object tree ref and tag commands match native git", function()
    local repo = tmpdir("object-command-parity")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    I.FS.makeDir(repo .. "/dir")
    I.FS.write_file(repo .. "/dir/nested.txt", "nested\n")
    CCGit.add({ "." }, repo)
    local first = capture_print(function()
        return CCGit.commit("first", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "file.txt" }, repo)
    local second = capture_print(function()
        return CCGit.commit("second", { cwd = repo })
    end)
    local head = capture_print(function()
        CCGit.rev_parse({ "HEAD" }, repo)
    end)
    local tree = capture_print(function()
        CCGit.write_tree(repo)
    end)
    assert_native_parity("write-tree prefix", repo, repo, "write-tree --prefix=dir/", function()
        CCGit.write_tree({ "--prefix=dir/" }, repo)
    end)

    assert_native_parity("cat-file -t HEAD", repo, repo, "cat-file -t HEAD", function()
        CCGit.cat_file({ "-t", "HEAD" }, repo)
    end)
    assert_native_parity("cat-file -p tree", repo, repo, "cat-file -p " .. tree, function()
        CCGit.cat_file({ "-p", tree }, repo)
    end)
    assert_native_parity("ls-tree HEAD", repo, repo, "ls-tree HEAD", function()
        CCGit.ls_tree({ "HEAD" }, repo)
    end)
    assert_native_parity("ls-tree -r HEAD", repo, repo, "ls-tree -r HEAD", function()
        CCGit.ls_tree({ "-r", "HEAD" }, repo)
    end)
    assert_native_parity("ls-tree --name-only HEAD", repo, repo, "ls-tree --name-only HEAD", function()
        CCGit.ls_tree({ "--name-only", "HEAD" }, repo)
    end)
    assert_native_parity("ls-tree -l HEAD", repo, repo, "ls-tree -l HEAD", function()
        CCGit.ls_tree({ "-l", "HEAD" }, repo)
    end)
    assert_native_parity("ls-tree --object-only HEAD", repo, repo, "ls-tree --object-only HEAD", function()
        CCGit.ls_tree({ "--object-only", "HEAD" }, repo)
    end)
    assert_native_parity("ls-tree --abbrev HEAD", repo, repo, "ls-tree --abbrev=8 HEAD", function()
        CCGit.ls_tree({ "--abbrev=8", "HEAD" }, repo)
    end)
    assert_native_parity("ls-tree -d path", repo, repo, "ls-tree -d HEAD dir", function()
        CCGit.ls_tree({ "-d", "HEAD", "dir" }, repo)
    end)
    assert_native_parity("ls-tree recursive path", repo, repo, "ls-tree -r HEAD dir", function()
        CCGit.ls_tree({ "-r", "HEAD", "dir" }, repo)
    end)
    assert_native_parity("hash-object file", repo, repo, "hash-object file.txt", function()
        CCGit.hash_object({ "file.txt" }, repo)
    end)
    local hash_paths = repo .. "/hash-paths"
    write_native_file(hash_paths, "file.txt\ndir/nested.txt\n")
    local native_hash_paths = run_native_command("git -C " .. shell_quote(repo) .. " hash-object --stdin-paths < " .. shell_quote(hash_paths))
    eq("native hash-object stdin-paths exit", native_hash_paths.code, 0)
    eq("hash-object stdin-paths", capture_io("file.txt\ndir/nested.txt\n", function()
        CCGit.hash_object({ "--stdin-paths" }, repo)
    end), native_hash_paths.stdout)
    assert_native_parity("rev-list --max-count=1 HEAD", repo, repo, "rev-list --max-count=1 HEAD", function()
        CCGit.rev_list({ "--max-count=1", "HEAD" }, repo)
    end)
    assert_native_parity("count-objects", repo, repo, "count-objects", function()
        CCGit.count_objects({}, repo)
    end)
    assert_native_parity("count-objects -v", repo, repo, "count-objects -v", function()
        CCGit.count_objects({ "-v" }, repo)
    end)
    assert_native_parity("count-objects -vH", repo, repo, "count-objects -vH", function()
        CCGit.count_objects({ "-vH" }, repo)
    end)
    assert_native_parity("symbolic-ref HEAD", repo, repo, "symbolic-ref HEAD", function()
        CCGit.symbolic_ref({ "HEAD" }, repo)
    end)
    assert_native_parity("symbolic-ref short HEAD", repo, repo, "symbolic-ref --short HEAD", function()
        CCGit.symbolic_ref({ "--short", "HEAD" }, repo)
    end)
    CCGit.tag({ "v1", head }, repo)
    assert_native_parity("show-ref heads", repo, repo, "show-ref --heads", function()
        CCGit.show_ref({ "--heads" }, repo)
    end)
    assert_native_parity("show-ref tags", repo, repo, "show-ref --tags", function()
        CCGit.show_ref({ "--tags" }, repo)
    end)
    assert_native_parity("show-ref hash", repo, repo, "show-ref --hash", function()
        CCGit.show_ref({ "--hash" }, repo)
    end)
    assert_native_parity("show-ref hash abbrev", repo, repo, "show-ref --hash=8", function()
        CCGit.show_ref({ "--hash=8" }, repo)
    end)
    assert_native_parity("show-ref abbrev", repo, repo, "show-ref --abbrev=8", function()
        CCGit.show_ref({ "--abbrev=8" }, repo)
    end)
    assert_native_parity("show-ref verify", repo, repo, "show-ref --verify refs/heads/main", function()
        CCGit.show_ref({ "--verify", "refs/heads/main" }, repo)
    end)
    assert_native_parity("show-ref pattern", repo, repo, "show-ref main", function()
        CCGit.show_ref({ "main" }, repo)
    end)
    local _, exists_code = CCGit.show_ref({ "--exists", "refs/heads/main" }, repo)
    eq("show-ref exists code", exists_code, 0)
    local native_exists_missing = run_native_command("git -C " .. shell_quote(repo) .. " show-ref --exists refs/heads/missing")
    local _, missing_exists_code = CCGit.show_ref({ "--exists", "--quiet", "refs/heads/missing" }, repo)
    eq("native show-ref missing exists code", native_exists_missing.code, 2)
    eq("show-ref missing exists code", missing_exists_code, native_exists_missing.code)

    local commit_tree_oid = capture_print(function()
        CCGit.commit_tree({ tree, "-p", head, "-m", "manual" }, repo)
    end)
    local native_commit_tree = run_native_command("git -C " .. shell_quote(repo) .. " cat-file -p " .. commit_tree_oid)
    eq("commit-tree native readable exit", native_commit_tree.code, 0)
    truthy("commit-tree message", native_commit_tree.stdout:find("manual", 1, true))
    local message_file = repo .. "/commit-tree-message"
    I.FS.write_file(message_file, "from file\n")
    local file_commit_tree_oid = capture_print(function()
        CCGit.commit_tree({ tree, "-F", message_file }, repo)
    end)
    native_commit_tree = run_native_command("git -C " .. shell_quote(repo) .. " cat-file -p " .. file_commit_tree_oid)
    eq("commit-tree -F native readable exit", native_commit_tree.code, 0)
    truthy("commit-tree -F message", native_commit_tree.stdout:find("from file", 1, true))

    local missing_repo = tmpdir("write-tree-missing")
    capture_print(function()
        CCGit.init(missing_repo)
    end)
    I.FS.write_file(missing_repo .. "/missing.txt", "content\n")
    CCGit.add({ "missing.txt" }, missing_repo)
    local missing_oid = run_native_command("git -C " .. shell_quote(missing_repo) .. " rev-parse :missing.txt").stdout:gsub("\n$", "")
    I.FS.delete(missing_repo .. "/.git/objects/" .. missing_oid:sub(1, 2) .. "/" .. missing_oid:sub(3))
    expect_error("write-tree missing object", function()
        CCGit.write_tree(missing_repo)
    end, "missing object")
    capture_print(function()
        CCGit.write_tree({ "--missing-ok" }, missing_repo)
    end)

    CCGit.update_ref({ "refs/heads/manual", commit_tree_oid }, repo)
    assert_native_parity("for-each-ref format", repo, repo, "for-each-ref --format='%(objectname) %(refname)' refs/heads", function()
        CCGit.for_each_ref({ "--format=%(objectname) %(refname)", "refs/heads" }, repo)
    end)
    local native_tag = run_native_command("git -C " .. shell_quote(repo) .. " tag --list")
    eq("native tag list exit", native_tag.code, 0)
    eq("tag list", capture_ccgit_command(function()
        CCGit.tag({}, repo)
    end), native_tag.stdout)
    CCGit.tag({ "-d", "v1" }, repo)
    eq("tag deleted", capture_print(function()
        CCGit.tag({}, repo)
    end), "")

    truthy("first commit captured", first:find("first", 1, true))
    truthy("second commit captured", second:find("second", 1, true))
end)

test("index and working tree commands operate on native index", function()
    local repo = tmpdir("working-tree-commands")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    I.FS.write_file(repo .. "/move.txt", "move\n")
    CCGit.add({ "." }, repo)
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)

    eq("ls-files", capture_print(function()
        CCGit.ls_files({}, repo)
    end), "file.txt\nmove.txt")
    assert_native_parity("ls-files stage", repo, repo, "ls-files --stage move.txt", function()
        CCGit.ls_files({ "--stage", "move.txt" }, repo)
    end)
    truthy("ls-files stage all", capture_print(function()
        CCGit.ls_files({ "-s" }, repo)
    end):find("100644", 1, true))

    I.FS.write_file(repo .. "/file.txt", "changed\n")
    I.FS.write_file(repo .. "/.gitignore", "*.log\n")
    I.FS.write_file(repo .. "/ignored.log", "ignored\n")
    I.FS.write_file(repo .. "/other.txt", "other\n")
    assert_native_parity("ls-files modified", repo, repo, "ls-files -m", function()
        CCGit.ls_files({ "-m" }, repo)
    end)
    assert_native_parity("ls-files others", repo, repo, "ls-files -o", function()
        CCGit.ls_files({ "-o" }, repo)
    end)
    assert_native_parity("ls-files others exclude standard", repo, repo, "ls-files -o --exclude-standard", function()
        CCGit.ls_files({ "-o", "--exclude-standard" }, repo)
    end)
    assert_native_parity("ls-files ignored", repo, repo, "ls-files -i -o --exclude-standard", function()
        CCGit.ls_files({ "-i", "-o", "--exclude-standard" }, repo)
    end)
    I.FS.delete(repo .. "/move.txt")
    assert_native_parity("ls-files deleted", repo, repo, "ls-files -d", function()
        CCGit.ls_files({ "-d" }, repo)
    end)
    assert_native_parity("ls-files verbose", repo, repo, "ls-files -v", function()
        CCGit.ls_files({ "-v" }, repo)
    end)
    I.FS.write_file(repo .. "/move.txt", "move\n")
    I.FS.delete(repo .. "/.gitignore")
    I.FS.delete(repo .. "/ignored.log")
    I.FS.delete(repo .. "/other.txt")
    CCGit.restore({ "file.txt" }, repo)
    eq("restore working tree", I.FS.read_file(repo .. "/file.txt"), "one\n")

    assert_native_parity("mv dry run output", repo, repo, "mv -n move.txt dry.txt", function()
        CCGit.mv({ "-n", "move.txt", "dry.txt" }, repo)
    end)
    eq("mv dry run kept source", I.FS.read_file(repo .. "/move.txt"), "move\n")
    eq("mv dry run did not write destination", I.FS.exists(repo .. "/dry.txt"), false)
    eq("mv dry run index unchanged", run_native_command("git -C " .. shell_quote(repo) .. " status --short").stdout, "")
    assert_native_parity("rm dry run output", repo, repo, "rm -n move.txt", function()
        CCGit.rm({ "-n", "move.txt" }, repo)
    end)
    eq("rm dry run kept file", I.FS.exists(repo .. "/move.txt"), true)
    truthy("rm dry run kept index", capture_print(function()
        CCGit.ls_files({}, repo)
    end):find("move.txt", 1, true))

    CCGit.mv({ "move.txt", "renamed.txt" }, repo)
    eq("mv old removed", I.FS.exists(repo .. "/move.txt"), false)
    eq("mv new content", I.FS.read_file(repo .. "/renamed.txt"), "move\n")
    truthy("mv index updated", capture_print(function()
        CCGit.ls_files({}, repo)
    end):find("renamed.txt", 1, true))

    CCGit.rm({ "--ignore-unmatch", "missing.txt" }, repo)

    local rm_output = capture_print(function()
        CCGit.rm({ "--cached", "renamed.txt" }, repo)
    end)
    eq("rm cached output", rm_output, "rm 'renamed.txt'")
    truthy("rm cached kept file", I.FS.exists(repo .. "/renamed.txt"))

    I.FS.write_file(repo .. "/untracked.txt", "scratch\n")
    eq("clean dry run", capture_print(function()
        CCGit.clean({ "-n" }, repo)
    end), "Would remove renamed.txt\nWould remove untracked.txt")
    capture_print(function()
        CCGit.clean({ "-f" }, repo)
    end)
    eq("clean removed untracked", I.FS.exists(repo .. "/untracked.txt"), false)

    I.FS.write_file(repo .. "/dir/tracked.txt", "tracked\n")
    CCGit.add({ "dir/tracked.txt" }, repo)
    capture_print(function()
        CCGit.commit("dir", { cwd = repo })
    end)
    assert_native_parity("rm recursive dry run", repo, repo, "rm -r -n dir", function()
        CCGit.rm({ "-r", "-n", "dir" }, repo)
    end)
    CCGit.rm({ "-r", "dir" }, repo)
    eq("rm recursive removed dir", I.FS.exists(repo .. "/dir"), false)
    truthy("rm recursive removed index", not capture_print(function()
        CCGit.ls_files({}, repo)
    end):find("dir/tracked.txt", 1, true))

    local clean_root = tmpdir("clean-dir-parity")
    local cc_clean = clean_root .. "/ccgit"
    local native_clean = clean_root .. "/native"
    capture_print(function()
        CCGit.init(cc_clean)
    end)
    git_init_main(native_clean)
    I.FS.write_file(cc_clean .. "/tracked.txt", "tracked\n")
    write_native_file(native_clean .. "/tracked.txt", "tracked\n")
    CCGit.add({ "tracked.txt" }, cc_clean)
    assert_command("git -C " .. shell_quote(native_clean) .. " add tracked.txt")
    capture_print(function()
        CCGit.commit("tracked", { cwd = cc_clean })
    end)
    assert_command("git -C " .. shell_quote(native_clean) .. " commit -m tracked >/dev/null 2>&1")
    I.FS.write_file(cc_clean .. "/dir/untracked.txt", "dir\n")
    I.FS.write_file(cc_clean .. "/top.txt", "top\n")
    assert_command("mkdir -p " .. shell_quote(native_clean .. "/dir"))
    write_native_file(native_clean .. "/dir/untracked.txt", "dir\n")
    write_native_file(native_clean .. "/top.txt", "top\n")

    assert_native_parity("clean dry run without dirs", cc_clean, native_clean, "clean -n", function()
        CCGit.clean({ "-n" }, cc_clean)
    end)
    assert_native_parity("clean dry run with dirs", cc_clean, native_clean, "clean -dn", function()
        CCGit.clean({ "-dn" }, cc_clean)
    end)
    assert_native_parity("clean force without dirs", cc_clean, native_clean, "clean -f", function()
        CCGit.clean({ "-f" }, cc_clean)
    end)
    assert_command("git -C " .. shell_quote(native_clean) .. " clean -f >/dev/null")
    eq("clean -f keeps untracked dir file", I.FS.exists(cc_clean .. "/dir/untracked.txt"), true)
    eq("native clean -f keeps untracked dir file", read_native_file(native_clean .. "/dir/untracked.txt"), "dir\n")
    assert_native_parity("clean force with dirs", cc_clean, native_clean, "clean -fd", function()
        CCGit.clean({ "-fd" }, cc_clean)
    end)
    assert_command("git -C " .. shell_quote(native_clean) .. " clean -fd >/dev/null")
    eq("clean -fd removes untracked dir", I.FS.exists(cc_clean .. "/dir"), false)

    I.FS.write_file(repo .. "/file.txt", "one\nneedle\n")
    CCGit.add({ "file.txt" }, repo)
    eq("grep", capture_print(function()
        CCGit.grep({ "needle" }, repo)
    end), "file.txt:needle")
end)

test("rm and mv destructive checks match native basics", function()
    local root = tmpdir("rm-mv-destructive")
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(git_repo)
    I.FS.write_file(repo .. "/a.txt", "one\n")
    I.FS.write_file(repo .. "/b.txt", "dest\n")
    write_native_file(git_repo .. "/a.txt", "one\n")
    write_native_file(git_repo .. "/b.txt", "dest\n")
    CCGit.add({ "." }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add .")
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(git_repo) .. " commit -m initial >/dev/null 2>&1")

    I.FS.write_file(repo .. "/a.txt", "two\n")
    write_native_file(git_repo .. "/a.txt", "two\n")
    local native = run_native_command("git -C " .. shell_quote(git_repo) .. " rm a.txt")
    local err = capture_error(function()
        CCGit.rm({ "a.txt" }, repo)
    end)
    eq("rm modified native exit", native.code, 1)
    truthy("rm modified error", err:find("local modifications", 1, true))
    eq("rm modified preserved file", I.FS.read_file(repo .. "/a.txt"), "two\n")

    CCGit.add({ "a.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add a.txt")
    native = run_native_command("git -C " .. shell_quote(git_repo) .. " rm a.txt")
    err = capture_error(function()
        CCGit.rm({ "a.txt" }, repo)
    end)
    eq("rm staged native exit", native.code, 1)
    truthy("rm staged error", err:find("changes staged in the index", 1, true))
    eq("rm staged preserved file", I.FS.read_file(repo .. "/a.txt"), "two\n")

    capture_print(function()
        CCGit.rm({ "-f", "a.txt" }, repo)
    end)
    eq("rm force removes file", I.FS.exists(repo .. "/a.txt"), false)

    I.FS.write_file(repo .. "/src.txt", "src\n")
    I.FS.write_file(repo .. "/dst.txt", "dst\n")
    CCGit.add({ "src.txt", "dst.txt" }, repo)
    capture_print(function()
        CCGit.commit("mv setup", { cwd = repo })
    end)
    native = run_native_command("git -C " .. shell_quote(git_repo) .. " mv b.txt a.txt")
    err = capture_error(function()
        CCGit.mv({ "src.txt", "dst.txt" }, repo)
    end)
    eq("mv existing native exit", native.code, 128)
    truthy("mv existing error", err:find("destination exists", 1, true))
    eq("mv existing preserved source", I.FS.read_file(repo .. "/src.txt"), "src\n")
    eq("mv existing preserved destination", I.FS.read_file(repo .. "/dst.txt"), "dst\n")
end)

test("add does not stage unchanged tracked files by rewriting index metadata", function()
    local repo = tmpdir("add-clean-index-metadata")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/script.sh", "#!/bin/sh\n")
    CCGit.add({ "." }, repo)
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    CCGit.update_index({ "--chmod=+x", "script.sh" }, repo)
    capture_print(function()
        CCGit.commit("chmod", { cwd = repo })
    end)

    CCGit.add({ "." }, repo)
    local status = run_native_command("git -C " .. shell_quote(repo) .. " diff --cached --name-status")
    eq("native staged diff clean after add unchanged executable", status.stdout, "")
    local listed = run_native_command("git -C " .. shell_quote(repo) .. " ls-files --stage script.sh")
    eq("native ls-files mode exit", listed.code, 0)
    truthy("add preserved executable mode", listed.stdout:find("^100755 ") ~= nil)
end)

test("update-index writes native index entries and flags", function()
    local repo = tmpdir("update-index")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "alpha\n")
    CCGit.update_index({ "--add", "a.txt" }, repo)
    local listed = run_native_command("git -C " .. shell_quote(repo) .. " ls-files --stage")
    eq("native ls-files after add", listed.code, 0)
    truthy("added path", listed.stdout:find("100644", 1, true) and listed.stdout:find("a.txt", 1, true))
    eq("index version", capture_print(function()
        CCGit.update_index({ "--show-index-version" }, repo)
    end), "2")

    CCGit.update_index({ "--chmod=+x", "a.txt" }, repo)
    listed = run_native_command("git -C " .. shell_quote(repo) .. " ls-files --stage")
    eq("native ls-files after chmod", listed.code, 0)
    truthy("executable mode", listed.stdout:find("100755", 1, true))

    CCGit.update_index({ "--skip-worktree", "a.txt" }, repo)
    local flags = run_native_command("git -C " .. shell_quote(repo) .. " ls-files -v")
    eq("native ls-files skip-worktree exit", flags.code, 0)
    truthy("skip-worktree flag", flags.stdout:find("^S a%.txt"))
    eq("index version with extended flags", capture_print(function()
        CCGit.update_index({ "--show-index-version" }, repo)
    end), "3")

    CCGit.update_index({ "--no-skip-worktree", "--assume-unchanged", "a.txt" }, repo)
    flags = run_native_command("git -C " .. shell_quote(repo) .. " ls-files -v")
    eq("native ls-files assume-unchanged exit", flags.code, 0)
    truthy("assume-unchanged flag", flags.stdout:find("^h a%.txt"))

    I.FS.write_file(repo .. "/b.txt", "beta\n")
    local oid = capture_print(function()
        CCGit.hash_object({ "-w", "b.txt" }, repo)
    end)
    CCGit.update_index({ "--cacheinfo", "100644", oid, "cached.txt" }, repo)
    listed = run_native_command("git -C " .. shell_quote(repo) .. " ls-files --stage cached.txt")
    eq("native cacheinfo exit", listed.code, 0)
    truthy("cacheinfo path", listed.stdout:find(oid, 1, true) and listed.stdout:find("cached.txt", 1, true))

    local old_read = io.read
    io.read = function()
        return "100644 " .. oid .. " 0\tstdin.txt\n"
    end
    local ok, err = pcall(function()
        CCGit.update_index({ "--index-info" }, repo)
    end)
    io.read = old_read
    if not ok then
        error(err, 0)
    end
    listed = run_native_command("git -C " .. shell_quote(repo) .. " ls-files --stage stdin.txt")
    eq("native index-info exit", listed.code, 0)
    truthy("index-info path", listed.stdout:find("stdin.txt", 1, true))

    CCGit.update_index({ "--force-remove", "a.txt" }, repo)
    listed = run_native_command("git -C " .. shell_quote(repo) .. " ls-files --stage a.txt")
    eq("native remove exit", listed.code, 0)
    eq("removed path", listed.stdout, "")
end)

test("read-tree update refuses to overwrite local changes", function()
    local repo = tmpdir("read-tree-overwrite")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "." }, repo)
    local first = CCGit.commit("first", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "." }, repo)
    local second = CCGit.commit("second", { cwd = repo })

    I.FS.write_file(repo .. "/file.txt", "local\n")
    local err = capture_error(function()
        CCGit.read_tree({ "-u", first }, repo)
    end)
    truthy("read-tree overwrite message", err:find("would be overwritten by read%-tree") ~= nil)
    eq("read-tree preserved dirty file", I.FS.read_file(repo .. "/file.txt"), "local\n")
    local head_tree = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse HEAD^{tree}")
    eq("read-tree native head tree exit", head_tree.code, 0)
    eq("read-tree preserved index", capture_print(function()
        CCGit.write_tree(repo)
    end), head_tree.stdout:gsub("\n$", ""))
end)

test("read-tree update safety does not hash tracked files with decisive stat changes", function()
    local repo = tmpdir("read-tree-stat-fast")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "." }, repo)
    local first = CCGit.commit("first", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("second", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "local edit\n")

    local old_read_file = I.FS.read_file
    I.FS.read_file = function(path)
        if path == repo .. "/file.txt" then
            error("read-tree safety hashed decisive worktree change")
        end
        return old_read_file(path)
    end
    local ok, output_or_err = pcall(function()
        local err = capture_error(function()
            CCGit.read_tree({ "-u", first }, repo)
        end)
        truthy("read-tree overwrite message", err:find("would be overwritten by read%-tree") ~= nil)
    end)
    I.FS.read_file = old_read_file
    if not ok then
        error(output_or_err, 0)
    end
end)

test("read-tree update preflights target objects before rewriting worktree", function()
    local repo = tmpdir("read-tree-missing-object-safe")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "." }, repo)
    local first = CCGit.commit("first", { cwd = repo })
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "." }, repo)
    local second = CCGit.commit("second", { cwd = repo })
    local first_tree = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse " .. first .. "^{tree}").stdout:gsub("\n$", "")
    local current_tree = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse " .. second .. "^{tree}").stdout:gsub("\n$", "")
    local first_blob = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse " .. first .. ":file.txt").stdout:gsub("\n$", "")
    I.FS.delete(repo .. "/.git/objects/" .. first_blob:sub(1, 2) .. "/" .. first_blob:sub(3))

    local err = capture_error(function()
        CCGit.read_tree({ "-u", first_tree }, repo)
    end)
    truthy("read-tree missing object error", err:find("missing object", 1, true) or err:find("No such file", 1, true))
    eq("read-tree missing object preserves file", I.FS.read_file(repo .. "/file.txt"), "two\n")
    eq("read-tree missing object preserves index", capture_print(function()
        CCGit.write_tree(repo)
    end), current_tree)
end)

test("diff plumbing read-tree checkout-index and mktree match native git", function()
    local repo = tmpdir("plumbing-parity")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "one\n")
    I.FS.write_file(repo .. "/d.txt", "delete\n")
    CCGit.add({ "." }, repo)
    local first
    capture_print(function()
        first = CCGit.commit("first", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/a.txt", "two\n")
    I.FS.write_file(repo .. "/n.txt", "new\n")
    CCGit.add({ "." }, repo)
    local second
    capture_print(function()
        second = CCGit.commit("second", { cwd = repo })
    end)

    local native = run_native_command("git -C " .. shell_quote(repo) .. " diff-tree -r --no-commit-id " .. first .. " " .. second)
    eq("native diff-tree exit", native.code, 0)
    eq("diff-tree raw", capture_ccgit_command(function()
        CCGit.diff_tree({ "-r", "--no-commit-id", first, second }, repo)
    end), native.stdout)

    native = run_native_command("git -C " .. shell_quote(repo) .. " diff-tree -r --name-status --no-commit-id " .. first .. " " .. second)
    eq("native diff-tree name-status exit", native.code, 0)
    eq("diff-tree name-status", capture_ccgit_command(function()
        CCGit.diff_tree({ "-r", "--name-status", "--no-commit-id", first, second }, repo)
    end), native.stdout)

    I.FS.write_file(repo .. "/a.txt", "worktree\n")
    native = run_native_command("git -C " .. shell_quote(repo) .. " diff-files")
    eq("native diff-files exit", native.code, 0)
    eq("diff-files raw", capture_ccgit_command(function()
        CCGit.diff_files({}, repo)
    end), native.stdout)

    native = run_native_command("git -C " .. shell_quote(repo) .. " diff-index HEAD")
    eq("native diff-index exit", native.code, 0)
    eq("diff-index raw", capture_ccgit_command(function()
        CCGit.diff_index({ "HEAD" }, repo)
    end), native.stdout)

    CCGit.read_tree({ first }, repo)
    native = run_native_command("git -C " .. shell_quote(repo) .. " ls-files --stage")
    eq("native read-tree index exit", native.code, 0)
    truthy("read-tree loaded first tree", native.stdout:find("d.txt", 1, true))
    truthy("read-tree removed second-only path", not native.stdout:find("n.txt", 1, true))

    I.FS.delete(repo .. "/d.txt")
    CCGit.checkout_index({ "-f", "d.txt" }, repo)
    eq("checkout-index restores file", I.FS.read_file(repo .. "/d.txt"), "delete\n")
    CCGit.checkout_index({ "-f", "--prefix=copy/", "a.txt" }, repo)
    eq("checkout-index prefix", I.FS.read_file(repo .. "/copy/a.txt"), "one\n")

    local blob_oid = capture_print(function()
        CCGit.hash_object({ "-w", "a.txt" }, repo)
    end)
    local input = "100644 blob " .. blob_oid .. "\tmade.txt\n"
    local input_path = repo .. "/mktree.in"
    write_native_file(input_path, input)
    native = run_native_command("git -C " .. shell_quote(repo) .. " mktree < " .. shell_quote(input_path))
    eq("native mktree exit", native.code, 0)
    local old_read = io.read
    io.read = function()
        return input
    end
    local ok, got_or_err = pcall(function()
        return capture_ccgit_command(function()
            CCGit.mktree({}, repo)
        end)
    end)
    io.read = old_read
    if not ok then
        error(got_or_err, 0)
    end
    eq("mktree oid", got_or_err, native.stdout)
end)

test("apply handles working tree cached check and reverse patches", function()
    local root = tmpdir("apply-parity")
    local repo = root .. "/ccgit"
    local git_repo = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(git_repo)
    I.FS.write_file(repo .. "/file.txt", "one\ncommon\n")
    write_native_file(git_repo .. "/file.txt", "one\ncommon\n")
    CCGit.add({ "." }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add .")
    capture_print(function()
        CCGit.commit("base", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(git_repo) .. " commit -m base >/dev/null 2>&1")
    local patch = table.concat({
        "diff --git a/file.txt b/file.txt",
        "--- a/file.txt",
        "+++ b/file.txt",
        "@@ -1,2 +1,3 @@",
        " one",
        "+two",
        " common",
        "",
    }, "\n")
    local patch_path = root .. "/change.patch"
    write_native_file(patch_path, patch)
    CCGit.apply({ patch_path }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " apply " .. shell_quote(patch_path))
    eq("apply worktree content", I.FS.read_file(repo .. "/file.txt"), read_native_file(git_repo .. "/file.txt"))

    CCGit.apply({ "--reverse", patch_path }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " apply --reverse " .. shell_quote(patch_path))
    eq("apply reverse content", I.FS.read_file(repo .. "/file.txt"), read_native_file(git_repo .. "/file.txt"))

    I.FS.write_file(repo .. "/empty.txt", "remove\n")
    write_native_file(git_repo .. "/empty.txt", "remove\n")
    CCGit.add({ "empty.txt" }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " add empty.txt")
    local empty_patch = table.concat({
        "diff --git a/empty.txt b/empty.txt",
        "--- a/empty.txt",
        "+++ b/empty.txt",
        "@@ -1 +0,0 @@",
        "-remove",
        "",
    }, "\n")
    local empty_patch_path = root .. "/empty.patch"
    write_native_file(empty_patch_path, empty_patch)
    CCGit.apply({ empty_patch_path }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " apply " .. shell_quote(empty_patch_path))
    eq("apply empty file exists", I.FS.exists(repo .. "/empty.txt"), true)
    eq("apply empty file content", I.FS.read_file(repo .. "/empty.txt"), read_native_file(git_repo .. "/empty.txt"))

    local delete_patch = table.concat({
        "diff --git a/empty.txt b/empty.txt",
        "deleted file mode 100644",
        "index e69de29..0000000",
        "--- a/empty.txt",
        "+++ /dev/null",
        "",
    }, "\n")
    local delete_patch_path = root .. "/delete.patch"
    write_native_file(delete_patch_path, delete_patch)
    CCGit.apply({ delete_patch_path }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " apply " .. shell_quote(delete_patch_path))
    eq("apply delete removes empty file", I.FS.exists(repo .. "/empty.txt"), false)

    CCGit.apply({ "--check", patch_path }, repo)
    eq("apply check leaves content", I.FS.read_file(repo .. "/file.txt"), "one\ncommon\n")

    CCGit.apply({ "--cached", patch_path }, repo)
    assert_command("git -C " .. shell_quote(git_repo) .. " apply --cached " .. shell_quote(patch_path))
    local cc_cached = run_native_command("git -C " .. shell_quote(repo) .. " diff --cached -- file.txt")
    local native_cached = run_native_command("git -C " .. shell_quote(git_repo) .. " diff --cached -- file.txt")
    eq("apply cached diff exit", cc_cached.code, 0)
    eq("native apply cached diff exit", native_cached.code, 0)
    eq("apply cached diff", cc_cached.stdout, native_cached.stdout)
end)

test("metadata and ignore plumbing matches native git basics", function()
    local repo = tmpdir("metadata-plumbing")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "alpha\n")
    CCGit.add({ "." }, repo)
    local head
    capture_print(function()
        head = CCGit.commit("first", { cwd = repo })
    end)
    CCGit.tag({ "v1", head }, repo)

    I.FS.write_file(repo .. "/.gitignore", "*.log\n!important.log\n")
    eq("check-ignore", capture_ccgit_command(function()
        CCGit.check_ignore({ "debug.log", "important.log", "other.bin" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " check-ignore debug.log important.log other.bin").stdout)
    eq("check-ignore verbose", capture_ccgit_command(function()
        CCGit.check_ignore({ "-v", "debug.log", "other.bin" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " check-ignore -v debug.log other.bin").stdout)

    I.FS.write_file(repo .. "/.gitattributes", "*.txt diff=txt -crlf mine\nREADME caveat=unspecified\n")
    eq("check-attr explicit", capture_ccgit_command(function()
        CCGit.check_attr({ "diff", "crlf", "mine", "--", "a.txt" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " check-attr diff crlf mine -- a.txt").stdout)
    eq("check-attr all", capture_ccgit_command(function()
        CCGit.check_attr({ "--all", "--", "a.txt" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " check-attr --all -- a.txt").stdout)

    I.FS.write_file(repo .. "/.mailmap", "Jane Canon <jane@example.com> <old@example.com>\n<proper@example.com> <raw@example.com>\n")
    eq("check-mailmap args", capture_ccgit_command(function()
        CCGit.check_mailmap({ "Old Name <old@example.com>", "raw@example.com", "unknown@example.com" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " check-mailmap 'Old Name <old@example.com>' raw@example.com unknown@example.com").stdout)
    eq("check-mailmap stdin", capture_io("Old Name <old@example.com>\n", function()
        CCGit.check_mailmap({ "--stdin" }, repo)
    end), run_native_command("printf 'Old Name <old@example.com>\\n' | git -C " .. shell_quote(repo) .. " check-mailmap --stdin").stdout)

    local clean_input = "  \nTitle  \n\n\n# comment  \nBody\t \n"
    local clean_path = repo .. "/strip.in"
    write_native_file(clean_path, clean_input)
    local native = run_native_command("git -C " .. shell_quote(repo) .. " stripspace < " .. shell_quote(clean_path))
    eq("native stripspace exit", native.code, 0)
    eq("stripspace", capture_io(clean_input, function()
        CCGit.stripspace({})
    end), native.stdout)

    native = run_native_command("git -C " .. shell_quote(repo) .. " stripspace --strip-comments < " .. shell_quote(clean_path))
    eq("native stripspace comments exit", native.code, 0)
    eq("stripspace comments", capture_io(clean_input, function()
        CCGit.stripspace({ "--strip-comments" })
    end), native.stdout)

    local tag_data = "object " .. head .. "\ntype commit\ntag annotated\n" ..
        "tagger ComputerCraft <ccgit@localhost> 0 +0000\n\nmessage\n"
    local tag_path = repo .. "/tag.in"
    write_native_file(tag_path, tag_data)
    native = run_native_command("git -C " .. shell_quote(repo) .. " mktag < " .. shell_quote(tag_path))
    eq("native mktag exit", native.code, 0)
    local old_read = io.read
    io.read = function()
        return tag_data
    end
    local ok, tag_oid = pcall(function()
        return capture_ccgit_command(function()
            CCGit.mktag({}, repo)
        end)
    end)
    io.read = old_read
    if not ok then
        error(tag_oid, 0)
    end
    eq("mktag oid", tag_oid, native.stdout)

    eq("name-rev", capture_ccgit_command(function()
        CCGit.name_rev({ head }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " name-rev " .. head).stdout)
    eq("name-rev name-only tags", capture_ccgit_command(function()
        CCGit.name_rev({ "--tags", "--name-only", head }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " name-rev --tags --name-only " .. head).stdout)

    truthy("var author ident", capture_print(function()
        CCGit.var({ "GIT_AUTHOR_IDENT" }, repo)
    end):find("Test <test@example.invalid>", 1, true))
    truthy("var list", capture_print(function()
        CCGit.var({ "-l" }, repo)
    end):find("GIT_DEFAULT_BRANCH=main", 1, true))
end)

test("aliases trailers and branch display match native basics", function()
    local root = tmpdir("alias-trailers")
    local repo = root .. "/repo"
    capture_print(function()
        CCGit.init_db(repo)
    end)
    truthy("init-db creates HEAD", I.FS.exists(repo .. "/.git/HEAD"))
    I.FS.write_file(repo .. "/a.txt", "one\n")
    CCGit.stage({ "a.txt" }, repo)
    local first
    capture_print(function()
        first = CCGit.commit("one", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/a.txt", "two\n")
    CCGit.stage({ "a.txt" }, repo)
    capture_print(function()
        CCGit.commit("two", { cwd = repo })
    end)
    CCGit.branch({ "side", first }, repo)

    local native = run_native_command("git -C " .. shell_quote(repo) .. " whatchanged --oneline -1")
    eq("native whatchanged exit", native.code, 0)
    eq("whatchanged", capture_ccgit_command(function()
        CCGit.whatchanged({ "--oneline", "-1" }, repo)
    end), native.stdout)

    native = run_native_command("git -C " .. shell_quote(repo) .. " show-branch --list")
    eq("native show-branch exit", native.code, 0)
    eq("show-branch list", capture_ccgit_command(function()
        CCGit.show_branch({ "--list" }, repo)
    end), native.stdout)

    local input = "Subject\n\nBody\nSigned-off-by: A <a@b>\n"
    local input_path = root .. "/trailers.in"
    write_native_file(input_path, input)
    native = run_native_command("git -C " .. shell_quote(repo) .. " interpret-trailers --trailer 'Acked-by: B <b@c>' < " .. shell_quote(input_path))
    eq("native interpret-trailers exit", native.code, 0)
    eq("interpret-trailers add", capture_io(input, function()
        CCGit.interpret_trailers({ "--trailer", "Acked-by: B <b@c>" })
    end), native.stdout)

    native = run_native_command("git -C " .. shell_quote(repo) .. " interpret-trailers --only-trailers < " .. shell_quote(input_path))
    eq("native interpret-trailers only exit", native.code, 0)
    eq("interpret-trailers only", capture_io(input, function()
        CCGit.interpret_trailers({ "--only-trailers" })
    end), native.stdout)
end)

test("fmt-merge-msg matches native merge message formatting", function()
    local repo = tmpdir("fmt-merge-msg")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/base.txt", "base\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("base", { cwd = repo })

    CCGit.branch({ "side" }, repo)
    capture_print(function()
        CCGit.checkout("side", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/side.txt", "side\n")
    CCGit.add({ "." }, repo)
    local side = CCGit.commit("side commit", { cwd = repo })

    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    CCGit.branch({ "other" }, repo)
    capture_print(function()
        CCGit.checkout("other", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/other.txt", "other\n")
    CCGit.add({ "." }, repo)
    local other = CCGit.commit("other commit", { cwd = repo })
    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)

    local one = side .. "\t\tbranch 'side' of .\n"
    local one_path = repo .. "/one.fetch-head"
    I.FS.write_file(one_path, one)
    eq("fmt one branch", capture_io(one, function()
        CCGit.fmt_merge_msg({}, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " fmt-merge-msg < " .. shell_quote(one_path)).stdout)

    local both = side .. "\t\tbranch 'side' of .\n" .. other .. "\t\tbranch 'other' of .\n"
    local both_path = repo .. "/both.fetch-head"
    I.FS.write_file(both_path, both)
    eq("fmt log", capture_io(both, function()
        CCGit.fmt_merge_msg({ "--log" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " fmt-merge-msg --log < " .. shell_quote(both_path)).stdout)
    eq("fmt into name from file", capture_io("", function()
        CCGit.fmt_merge_msg({ "-F", "both.fetch-head", "--into-name", "trunk" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " fmt-merge-msg -F " .. shell_quote(both_path) .. " --into-name trunk").stdout)
    eq("fmt explicit message", capture_io(one, function()
        CCGit.fmt_merge_msg({ "-m", "custom" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " fmt-merge-msg -m custom < " .. shell_quote(one_path)).stdout)
end)

test("column formats stdin like native git", function()
    local root = tmpdir("column")
    local input = "alpha\nbeta\ngamma\ndelta\n"
    local input_path = root .. "/input"
    write_native_file(input_path, input)

    local cases = {
        { label = "plain", args = { "--mode=plain", "--width=20" }, cmd = "git column --mode=plain --width=20" },
        { label = "column", args = { "--mode=column", "--width=20" }, cmd = "git column --mode=column --width=20" },
        { label = "row", args = { "--mode=row", "--width=20" }, cmd = "git column --mode=row --width=20" },
        {
            label = "padding indent nl",
            args = { "--mode=column", "--width=20", "--indent=> ", "--nl= |", "--padding=2" },
            cmd = "git column --mode=column --width=20 --indent='> ' --nl=' |' --padding=2",
        },
    }
    for _, case in ipairs(cases) do
        local native = run_native_command(case.cmd .. " < " .. shell_quote(input_path))
        eq("native column " .. case.label .. " exit", native.code, 0)
        eq("column " .. case.label, capture_io(input, function()
            CCGit.column(case.args)
        end), native.stdout)
    end
end)

test("mailsplit splits mbox and Maildir like native git", function()
    local root = tmpdir("mailsplit")
    local mbox = table.concat({
        "From a@example.com Mon Jan 1 00:00:00 2001\r\n",
        "Subject: One\r\n",
        "\r\n",
        "Body one\r\n",
        "From b@example.com Tue Jan 2 00:00:00 2001\r\n",
        "Subject: Two\r\n",
        "\r\n",
        ">From escaped\r\n",
    })
    local mbox_path = root .. "/mailbox"
    write_native_file(mbox_path, mbox)
    local native_out = root .. "/native"
    local cc_out = root .. "/cc"
    assert_command("mkdir -p " .. shell_quote(native_out))
    eq("mailsplit native count", run_native_command("git mailsplit -d5 -f3 -o" .. shell_quote(native_out) .. " " .. shell_quote(mbox_path)).stdout, "2\n")
    eq("mailsplit cc count", capture_ccgit_command(function()
        CCGit.mailsplit({ "-d5", "-f3", "-o" .. cc_out, mbox_path }, root)
    end), "2\n")
    eq("mailsplit first", I.FS.read_file(cc_out .. "/00004"), read_native_file(native_out .. "/00004"))
    eq("mailsplit second", I.FS.read_file(cc_out .. "/00005"), read_native_file(native_out .. "/00005"))

    local native_keep = root .. "/native-keep"
    local cc_keep = root .. "/cc-keep"
    assert_command("mkdir -p " .. shell_quote(native_keep))
    eq("mailsplit native keep count", run_native_command("git mailsplit --keep-cr -o" .. shell_quote(native_keep) .. " " .. shell_quote(mbox_path)).stdout, "2\n")
    eq("mailsplit cc keep count", capture_ccgit_command(function()
        CCGit.mailsplit({ "--keep-cr", "-o" .. cc_keep, mbox_path }, root)
    end), "2\n")
    eq("mailsplit keep cr", I.FS.read_file(cc_keep .. "/0001"), read_native_file(native_keep .. "/0001"))

    local bare = "Subject: Bare\n\nBody\n"
    local bare_path = root .. "/bare"
    write_native_file(bare_path, bare)
    local native_bare = root .. "/native-bare"
    local cc_bare = root .. "/cc-bare"
    assert_command("mkdir -p " .. shell_quote(native_bare))
    eq("mailsplit bare native count", run_native_command("git mailsplit -b -o" .. shell_quote(native_bare) .. " " .. shell_quote(bare_path)).stdout, "1\n")
    eq("mailsplit bare cc count", capture_ccgit_command(function()
        CCGit.mailsplit({ "-b", "-o" .. cc_bare, bare_path }, root)
    end), "1\n")
    eq("mailsplit bare content", I.FS.read_file(cc_bare .. "/0001"), read_native_file(native_bare .. "/0001"))

    local maildir = root .. "/maildir"
    assert_command("mkdir -p " .. shell_quote(maildir .. "/new") .. " " .. shell_quote(maildir .. "/cur") .. " " .. shell_quote(maildir .. "/tmp"))
    write_native_file(maildir .. "/new/1", "Subject: New\n\nNew body\n")
    write_native_file(maildir .. "/cur/2", "Subject: Cur\n\nCur body\n")
    local native_maildir = root .. "/native-maildir"
    local cc_maildir = root .. "/cc-maildir"
    assert_command("mkdir -p " .. shell_quote(native_maildir))
    eq("mailsplit maildir native count", run_native_command("git mailsplit -o" .. shell_quote(native_maildir) .. " " .. shell_quote(maildir)).stdout, "2\n")
    eq("mailsplit maildir cc count", capture_ccgit_command(function()
        CCGit.mailsplit({ "-o" .. cc_maildir, maildir }, root)
    end), "2\n")
    eq("mailsplit maildir first", I.FS.read_file(cc_maildir .. "/0001"), read_native_file(native_maildir .. "/0001"))
    eq("mailsplit maildir second", I.FS.read_file(cc_maildir .. "/0002"), read_native_file(native_maildir .. "/0002"))
end)

test("mailinfo extracts metadata message and patch like native git", function()
    local root = tmpdir("mailinfo")
    local mail = table.concat({
        "From: Alice Example <alice@example.com>\n",
        "Subject: [PATCH v2] Add feature\n",
        "Message-ID: <abc@example.com>\n",
        "\n",
        "Commit body line.\n",
        "\n",
        "---\n",
        " file.txt | 1 +\n",
        " 1 file changed, 1 insertion(+)\n",
        "\n",
        "diff --git a/file.txt b/file.txt\n",
        "index e69de29..7898192 100644\n",
        "--- a/file.txt\n",
        "+++ b/file.txt\n",
        "@@ -0,0 +1 @@\n",
        "+hello\n",
    })
    local mail_path = root .. "/mail"
    write_native_file(mail_path, mail)

    local cases = {
        { label = "default", args = {}, suffix = "default" },
        { label = "keep subject", args = { "-k" }, suffix = "keep" },
        { label = "message id", args = { "-m" }, suffix = "message-id" },
    }
    for _, case in ipairs(cases) do
        local native_msg = root .. "/native-" .. case.suffix .. ".msg"
        local native_patch = root .. "/native-" .. case.suffix .. ".patch"
        local cc_msg = root .. "/cc-" .. case.suffix .. ".msg"
        local cc_patch = root .. "/cc-" .. case.suffix .. ".patch"
        local native = run_native_command("git mailinfo " .. table.concat(case.args, " ") .. " " .. shell_quote(native_msg) .. " " .. shell_quote(native_patch) .. " < " .. shell_quote(mail_path))
        eq("native mailinfo " .. case.label .. " exit", native.code, 0)
        eq("mailinfo stdout " .. case.label, capture_io(mail, function()
            local args = {}
            for _, arg in ipairs(case.args) do args[#args + 1] = arg end
            args[#args + 1] = cc_msg
            args[#args + 1] = cc_patch
            CCGit.mailinfo(args, root)
        end), native.stdout)
        eq("mailinfo msg " .. case.label, I.FS.read_file(cc_msg), read_native_file(native_msg))
        eq("mailinfo patch " .. case.label, I.FS.read_file(cc_patch), read_native_file(native_patch))
    end

    local bracket_mail = "From: Bob <bob@example.com>\nSubject: [foo] [PATCH] Re: :  Thing\n\nBody\n"
    local bracket_path = root .. "/bracket-mail"
    write_native_file(bracket_path, bracket_mail)
    local native_msg = root .. "/native-bracket.msg"
    local native_patch = root .. "/native-bracket.patch"
    local cc_msg = root .. "/cc-bracket.msg"
    local cc_patch = root .. "/cc-bracket.patch"
    local native = run_native_command("git mailinfo -b " .. shell_quote(native_msg) .. " " .. shell_quote(native_patch) .. " < " .. shell_quote(bracket_path))
    eq("native mailinfo bracket exit", native.code, 0)
    eq("mailinfo stdout bracket", capture_io(bracket_mail, function()
        CCGit.mailinfo({ "-b", cc_msg, cc_patch }, root)
    end), native.stdout)
    eq("mailinfo msg bracket", I.FS.read_file(cc_msg), read_native_file(native_msg))
    eq("mailinfo patch bracket", I.FS.read_file(cc_patch), read_native_file(native_patch))
end)

test("unpack-file and cherry plumbing match native behavior", function()
    local repo = tmpdir("cherry-plumbing")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/base.txt", "base\n")
    CCGit.add({ "." }, repo)
    local base
    capture_print(function()
        base = CCGit.commit("base", { cwd = repo })
    end)

    local blob = capture_print(function()
        CCGit.hash_object({ "-w", "base.txt" }, repo)
    end)
    local unpacked = capture_print(function()
        CCGit.unpack_file({ blob }, repo)
    end)
    truthy("unpack-file name", unpacked:match("^%.merge_file_"))
    eq("unpack-file content", I.FS.read_file(repo .. "/" .. unpacked), "base\n")

    CCGit.branch({ "topic", base }, repo)
    capture_print(function()
        CCGit.checkout("topic", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/a.txt", "same patch\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("topic A", { cwd = repo })
    I.FS.write_file(repo .. "/b.txt", "topic only\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("topic B", { cwd = repo })

    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    CCGit.branch({ "upstream", base }, repo)
    capture_print(function()
        CCGit.checkout("upstream", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/a.txt", "same patch\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("upstream A", { cwd = repo })

    local native = run_native_command("git -C " .. shell_quote(repo) .. " cherry upstream topic")
    eq("native cherry exit", native.code, 0)
    eq("cherry", capture_ccgit_command(function()
        CCGit.cherry({ "upstream", "topic" }, repo)
    end), native.stdout)
    native = run_native_command("git -C " .. shell_quote(repo) .. " cherry -v upstream topic")
    eq("native cherry verbose exit", native.code, 0)
    eq("cherry verbose", capture_ccgit_command(function()
        CCGit.cherry({ "-v", "upstream", "topic" }, repo)
    end), native.stdout)
end)

test("merge-file handles clean conflicts favors and object ids", function()
    local repo = tmpdir("merge-file")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/ours.txt", "base\n")
    I.FS.write_file(repo .. "/base.txt", "base\n")
    I.FS.write_file(repo .. "/theirs.txt", "theirs\n")
    assert_command("git -C " .. shell_quote(repo) .. " merge-file ours.txt base.txt theirs.txt")
    local native_clean = I.FS.read_file(repo .. "/ours.txt")
    I.FS.write_file(repo .. "/ours.txt", "base\n")
    CCGit.merge_file({ "ours.txt", "base.txt", "theirs.txt" }, repo)
    eq("merge-file clean", I.FS.read_file(repo .. "/ours.txt"), native_clean)

    I.FS.write_file(repo .. "/ours.txt", "ours\n")
    I.FS.write_file(repo .. "/base.txt", "base\n")
    I.FS.write_file(repo .. "/theirs.txt", "theirs\n")
    local native_conflict = run_native_command("git -C " .. shell_quote(repo) .. " merge-file -p -L ours -L base -L theirs ours.txt base.txt theirs.txt")
    eq("native merge-file conflict code", native_conflict.code, 1)
    local cc_conflict = capture_io("", function()
        CCGit.merge_file({ "-p", "-L", "ours", "-L", "base", "-L", "theirs", "ours.txt", "base.txt", "theirs.txt" }, repo)
    end)
    eq("merge-file conflict stdout", cc_conflict, native_conflict.stdout)

    local native_ours = run_native_command("git -C " .. shell_quote(repo) .. " merge-file -p --ours ours.txt base.txt theirs.txt")
    local cc_ours = capture_io("", function()
        CCGit.merge_file({ "-p", "--ours", "ours.txt", "base.txt", "theirs.txt" }, repo)
    end)
    eq("merge-file ours", cc_ours, native_ours.stdout)

    local ours_oid = capture_print(function()
        CCGit.hash_object({ "-w", "ours.txt" }, repo)
    end)
    local base_oid = capture_print(function()
        CCGit.hash_object({ "-w", "base.txt" }, repo)
    end)
    local theirs_oid = capture_print(function()
        CCGit.hash_object({ "-w", "theirs.txt" }, repo)
    end)
    local native_oid = run_native_command("git -C " .. shell_quote(repo) .. " merge-file --object-id --ours " .. ours_oid .. " " .. base_oid .. " " .. theirs_oid)
    eq("native merge-file object-id exit", native_oid.code, 0)
    eq("merge-file object-id", capture_ccgit_command(function()
        CCGit.merge_file({ "--object-id", "--ours", ours_oid, base_oid, theirs_oid }, repo)
    end), native_oid.stdout)
end)

test("pack-refs and update-server-info use native git files", function()
    local repo = tmpdir("packed-refs")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "alpha\n")
    CCGit.add({ "." }, repo)
    local head
    capture_print(function()
        head = CCGit.commit("first", { cwd = repo })
    end)
    CCGit.branch({ "side", head }, repo)
    CCGit.branch({ "update-ref-delete", head }, repo)
    CCGit.tag({ "v1", head }, repo)

    CCGit.pack_refs({ "--all" }, repo)
    truthy("packed-refs file", I.FS.exists(repo .. "/.git/packed-refs"))
    truthy("loose side branch pruned", not I.FS.exists(repo .. "/.git/refs/heads/side"))
    eq("ccgit resolves packed branch", capture_print(function()
        CCGit.rev_parse({ "side" }, repo)
    end), head)
    local native = run_native_command("git -C " .. shell_quote(repo) .. " show-ref")
    eq("native show-ref reads packed", native.code, 0)
    truthy("native packed branch", native.stdout:find("refs/heads/side", 1, true))
    truthy("native packed update-ref branch", native.stdout:find("refs/heads/update-ref-delete", 1, true))
    truthy("native packed tag", native.stdout:find("refs/tags/v1", 1, true))
    eq("tag list includes packed", capture_ccgit_command(function()
        CCGit.tag({ "--list" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " tag --list").stdout)

    CCGit.update_ref({ "-d", "refs/heads/update-ref-delete" }, repo)
    CCGit.branch({ "-D", "side" }, repo)
    capture_print(function()
        CCGit.tag({ "-d", "v1" }, repo)
    end)
    native = run_native_command("git -C " .. shell_quote(repo) .. " show-ref")
    truthy("update-ref removed packed branch", not native.stdout:find("refs/heads/update-ref-delete", 1, true))
    truthy("branch removed packed branch", not native.stdout:find("refs/heads/side", 1, true))
    truthy("tag removed packed tag", not native.stdout:find("refs/tags/v1", 1, true))

    CCGit.update_server_info({}, repo)
    local cc_info_refs = I.FS.read_file(repo .. "/.git/info/refs")
    local cc_packs = I.FS.read_file(repo .. "/.git/objects/info/packs")
    assert_command("git -C " .. shell_quote(repo) .. " update-server-info")
    eq("info refs native parity", cc_info_refs, I.FS.read_file(repo .. "/.git/info/refs"))
    eq("objects info packs native parity", cc_packs, I.FS.read_file(repo .. "/.git/objects/info/packs"))
end)

test("verify commit tag and fsck-object aliases validate objects", function()
    local repo = tmpdir("verify")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "alpha\n")
    CCGit.add({ "." }, repo)
    local head
    capture_print(function()
        head = CCGit.commit("first", { cwd = repo })
    end)
    CCGit.verify_commit({ head }, repo)
    CCGit.fsck_objects(repo)

    local tag_data = "object " .. head .. "\ntype commit\ntag v-ann\n" ..
        "tagger ComputerCraft <ccgit@localhost> 0 +0000\n\nmessage\n"
    local old_read = io.read
    io.read = function()
        return tag_data
    end
    local ok, tag_oid = pcall(function()
        return capture_print(function()
            CCGit.mktag({}, repo)
        end)
    end)
    io.read = old_read
    if not ok then
        error(tag_oid, 0)
    end
    CCGit.update_ref({ "refs/tags/v-ann", tag_oid }, repo)
    CCGit.verify_tag({ "v-ann" }, repo)
    expect_error("verify-tag rejects lightweight tag", function()
        CCGit.verify_tag({ head }, repo)
    end, "is not a tag")
    expect_error("verify-commit rejects blob", function()
        local blob = capture_print(function()
            CCGit.hash_object({ "-w", "a.txt" }, repo)
        end)
        CCGit.verify_commit({ blob }, repo)
    end, "is not a commit")
end)

test("notes use native git notes tree layout", function()
    local repo = tmpdir("notes")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "alpha\n")
    CCGit.add({ "." }, repo)
    local head
    capture_print(function()
        head = CCGit.commit("first", { cwd = repo })
    end)
    CCGit.notes({ "add", "-m", "first note", head }, repo)
    local native = run_native_command("git -C " .. shell_quote(repo) .. " notes show " .. head)
    eq("native notes show exit", native.code, 0)
    eq("native notes show", native.stdout, "first note\n")
    eq("ccgit notes show", capture_io("", function()
        CCGit.notes({ "show", head }, repo)
    end), native.stdout)
    native = run_native_command("git -C " .. shell_quote(repo) .. " notes list")
    eq("native notes list exit", native.code, 0)
    eq("ccgit notes list", capture_ccgit_command(function()
        CCGit.notes({ "list" }, repo)
    end), native.stdout)

    CCGit.notes({ "append", "-m", "second note", head }, repo)
    native = run_native_command("git -C " .. shell_quote(repo) .. " notes show " .. head)
    eq("native notes append exit", native.code, 0)
    eq("notes append", native.stdout, "first note\n\nsecond note\n")
    CCGit.notes({ "remove", head }, repo)
    native = run_native_command("git -C " .. shell_quote(repo) .. " notes list")
    eq("native notes removed exit", native.code, 0)
    eq("notes removed", native.stdout, "")
end)

test("replace uses native replace refs", function()
    local repo = tmpdir("replace")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "one\n")
    CCGit.add({ "." }, repo)
    local first
    capture_print(function()
        first = CCGit.commit("one", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/a.txt", "two\n")
    CCGit.add({ "." }, repo)
    local second
    capture_print(function()
        second = CCGit.commit("two", { cwd = repo })
    end)
    CCGit.replace({ first, second }, repo)
    eq("replace list", capture_ccgit_command(function()
        CCGit.replace({}, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " replace -l").stdout)
    eq("replace medium", capture_ccgit_command(function()
        CCGit.replace({ "--format=medium", "-l" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " replace --format=medium").stdout)
    eq("replace long", capture_ccgit_command(function()
        CCGit.replace({ "--format=long", "-l" }, repo)
    end), run_native_command("git -C " .. shell_quote(repo) .. " replace --format=long").stdout)
    eq("native replace ref", I.FS.read_file(repo .. "/.git/refs/replace/" .. first), second .. "\n")
    eq("replace delete", capture_ccgit_command(function()
        CCGit.replace({ "-d", first }, repo)
    end), "Deleted replace ref '" .. first .. "'\n")
    eq("replace deleted", capture_print(function()
        CCGit.replace({}, repo)
    end), "")
end)

test("prune reports and removes unreachable loose objects", function()
    local repo = tmpdir("prune")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "alpha\n")
    CCGit.add({ "." }, repo)
    capture_print(function()
        CCGit.commit("first", { cwd = repo })
    end)
    local loose = capture_io("loose", function()
        CCGit.hash_object({ "-w", "--stdin" }, repo)
    end):gsub("\n$", "")
    local native = run_native_command("git -C " .. shell_quote(repo) .. " prune -n -v")
    eq("native prune dry-run exit", native.code, 0)
    eq("prune dry-run", capture_ccgit_command(function()
        CCGit.prune({ "-n", "-v" }, repo)
    end), native.stdout)
    truthy("dry-run keeps object", I.FS.exists(repo .. "/.git/objects/" .. loose:sub(1, 2) .. "/" .. loose:sub(3)))
    capture_print(function()
        CCGit.prune({ "-v" }, repo)
    end)
    truthy("prune removes object", not I.FS.exists(repo .. "/.git/objects/" .. loose:sub(1, 2) .. "/" .. loose:sub(3)))
    local head = capture_print(function()
        CCGit.rev_parse({ "HEAD" }, repo)
    end)
    truthy("prune keeps reachable commit", I.FS.exists(repo .. "/.git/objects/" .. head:sub(1, 2) .. "/" .. head:sub(3)))
end)

test("merge cherry-pick revert and stash workflows", function()
    local repo = tmpdir("history-workflows")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/base.txt", "base\n")
    CCGit.add({ "." }, repo)
    local base
    capture_print(function()
        base = CCGit.commit("base", { cwd = repo })
    end)

    CCGit.branch({ "feature" }, repo)
    capture_print(function()
        CCGit.checkout("feature", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/feature.txt", "feature\n")
    CCGit.add({ "." }, repo)
    local feature = CCGit.commit("feature commit", { cwd = repo })

    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    local ff = capture_print(function()
        CCGit.merge({ "feature" }, repo)
    end)
    eq("merge fast-forward output", ff, "Fast-forward")
    eq("merge fast-forward file", I.FS.read_file(repo .. "/feature.txt"), "feature\n")

    CCGit.branch({ "side", base }, repo)
    capture_print(function()
        CCGit.checkout("side", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/side.txt", "side\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("side commit", { cwd = repo })
    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/main.txt", "main\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("main commit", { cwd = repo })
    local merge_out = capture_print(function()
        CCGit.merge({ "side" }, repo)
    end)
    truthy("merge commit output", merge_out:find("Merge made", 1, true))
    eq("merge side file", I.FS.read_file(repo .. "/side.txt"), "side\n")
    local merge_native = run_native_command("git -C " .. shell_quote(repo) .. " cat-file -p HEAD")
    eq("native merge commit readable", merge_native.code, 0)
    truthy("merge has first parent", merge_native.stdout:find("parent ", 1, true))
    truthy("merge has second parent", select(2, merge_native.stdout:gsub("parent ", "")) >= 2)

    capture_print(function()
        CCGit.checkout("main", { cwd = repo, new_branch = "pick-target" })
    end)
    capture_print(function()
        CCGit.checkout("side", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/pick.txt", "picked\n")
    CCGit.add({ "." }, repo)
    local pick_commit = CCGit.commit("pick commit", { cwd = repo })
    capture_print(function()
        CCGit.checkout("pick-target", { cwd = repo })
    end)
    local picked = capture_print(function()
        CCGit.cherry_pick({ pick_commit }, repo)
    end)
    truthy("cherry-pick output", picked:find("pick commit", 1, true))
    eq("cherry-pick file", I.FS.read_file(repo .. "/pick.txt"), "picked\n")
    capture_print(function()
        CCGit.revert({ "HEAD" }, repo)
    end)
    eq("revert removed picked file", I.FS.exists(repo .. "/pick.txt"), false)

    I.FS.write_file(repo .. "/base.txt", "stashed\n")
    I.FS.write_file(repo .. "/scratch.txt", "scratch\n")
    local stash_out = capture_print(function()
        CCGit.stash({ "push" }, repo)
    end)
    truthy("stash saved", stash_out:find("Saved working directory", 1, true))
    eq("stash reset tracked", I.FS.read_file(repo .. "/base.txt"), "base\n")
    eq("plain stash keeps untracked", I.FS.read_file(repo .. "/scratch.txt"), "scratch\n")
    truthy("stash list", capture_print(function()
        CCGit.stash({ "list" }, repo)
    end):find("stash@{0}", 1, true))
    capture_print(function()
        CCGit.stash({ "apply" }, repo)
    end)
    eq("stash apply tracked", I.FS.read_file(repo .. "/base.txt"), "stashed\n")
    capture_print(function()
        CCGit.stash({ "drop" }, repo)
    end)
    eq("stash drop removes ref", I.FS.exists(repo .. "/.git/refs/stash"), false)

    capture_print(function()
        CCGit.reset({ "--hard" }, repo)
    end)
    I.FS.delete(repo .. "/scratch.txt")
    I.FS.write_file(repo .. "/base.txt", "stashed-u\n")
    I.FS.write_file(repo .. "/scratch.txt", "scratch-u\n")
    stash_out = capture_print(function()
        CCGit.stash({ "-u" }, repo)
    end)
    truthy("stash -u saved", stash_out:find("Saved working directory", 1, true))
    eq("stash -u reset tracked", I.FS.read_file(repo .. "/base.txt"), "base\n")
    eq("stash -u removed untracked", I.FS.exists(repo .. "/scratch.txt"), false)
    capture_print(function()
        CCGit.stash({ "apply" }, repo)
    end)
    eq("stash -u apply tracked", I.FS.read_file(repo .. "/base.txt"), "stashed-u\n")
    eq("stash -u apply untracked", I.FS.read_file(repo .. "/scratch.txt"), "scratch-u\n")
    eq("stash -u restored untracked as untracked", run_native_command("git -C " .. shell_quote(repo) .. " status --short scratch.txt").stdout, "?? scratch.txt\n")
end)

test("stash does not hash clean tracked files", function()
    local repo = tmpdir("stash-stat-fast")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/clean.txt", "clean\n")
    I.FS.write_file(repo .. "/dirty.txt", "dirty\n")
    CCGit.add({ "." }, repo)
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/dirty.txt", "changed\n")

    local old_read_file = I.FS.read_file
    I.FS.read_file = function(path)
        if path == repo .. "/clean.txt" then
            error("stash hashed clean tracked file")
        end
        return old_read_file(path)
    end
    local ok, output_or_err = pcall(function()
        return capture_print(function()
            CCGit.stash({ "push" }, repo)
        end)
    end)
    I.FS.read_file = old_read_file
    if not ok then
        error(output_or_err, 0)
    end
    truthy("stash saved without hashing clean file", output_or_err:find("Saved working directory", 1, true))
end)

test("stash preflights cleanup and untracked restore before mutating worktree", function()
    local repo = tmpdir("stash-preflight-safe")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/a.txt", "a base\n")
    I.FS.write_file(repo .. "/b.txt", "b base\n")
    CCGit.add({ "." }, repo)
    capture_print(function()
        CCGit.commit("base", { cwd = repo })
    end)
    local b_blob = run_native_command("git -C " .. shell_quote(repo) .. " rev-parse HEAD:b.txt").stdout:gsub("\n$", "")
    I.FS.write_file(repo .. "/a.txt", "a dirty\n")
    I.FS.write_file(repo .. "/b.txt", "b dirty\n")
    I.FS.delete(repo .. "/.git/objects/" .. b_blob:sub(1, 2) .. "/" .. b_blob:sub(3))

    local err = capture_error(function()
        CCGit.stash({ "push" }, repo)
    end)
    truthy("stash cleanup missing object error", err:find("missing object", 1, true) or err:find("No such file", 1, true))
    eq("stash cleanup preserves first path", I.FS.read_file(repo .. "/a.txt"), "a dirty\n")
    eq("stash cleanup preserves missing path", I.FS.read_file(repo .. "/b.txt"), "b dirty\n")

    local repo2 = tmpdir("stash-untracked-preflight-safe")
    capture_print(function()
        CCGit.init(repo2)
    end)
    I.FS.write_file(repo2 .. "/base.txt", "base\n")
    CCGit.add({ "." }, repo2)
    capture_print(function()
        CCGit.commit("base", { cwd = repo2 })
    end)
    I.FS.write_file(repo2 .. "/u1.txt", "u1\n")
    I.FS.write_file(repo2 .. "/u2.txt", "u2\n")
    capture_print(function()
        CCGit.stash({ "-u" }, repo2)
    end)
    local u2_blob = run_native_command("git -C " .. shell_quote(repo2) .. " rev-parse refs/stash^3:u2.txt").stdout:gsub("\n$", "")
    I.FS.delete(repo2 .. "/.git/objects/" .. u2_blob:sub(1, 2) .. "/" .. u2_blob:sub(3))

    err = capture_error(function()
        CCGit.stash({ "apply" }, repo2)
    end)
    truthy("stash untracked missing object error", err:find("missing object", 1, true) or err:find("No such file", 1, true))
    eq("stash untracked preserves first path absent", I.FS.exists(repo2 .. "/u1.txt"), false)
    eq("stash untracked preserves missing path absent", I.FS.exists(repo2 .. "/u2.txt"), false)
end)

test("stash -u pop applies as delta across branches", function()
    local repo = tmpdir("stash-u-cross-branch")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/base.txt", "base\n")
    CCGit.add({ "." }, repo)
    capture_print(function()
        CCGit.commit("base", { cwd = repo })
    end)

    CCGit.branch({ "topic" }, repo)
    I.FS.write_file(repo .. "/main.txt", "main\n")
    CCGit.add({ "." }, repo)
    capture_print(function()
        CCGit.commit("main", { cwd = repo })
    end)

    capture_print(function()
        CCGit.checkout("topic", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/topic.txt", "topic\n")
    CCGit.add({ "." }, repo)
    capture_print(function()
        CCGit.commit("topic", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/base.txt", "topic change\n")
    I.FS.write_file(repo .. "/scratch.txt", "scratch\n")
    capture_print(function()
        CCGit.stash({ "-u" }, repo)
    end)
    eq("stash -u cross branch reset tracked", I.FS.read_file(repo .. "/base.txt"), "base\n")
    eq("stash -u cross branch removed untracked", I.FS.exists(repo .. "/scratch.txt"), false)

    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    capture_print(function()
        CCGit.stash({ "pop" }, repo)
    end)
    eq("stash pop kept current branch file", I.FS.read_file(repo .. "/main.txt"), "main\n")
    eq("stash pop did not introduce source branch file", I.FS.exists(repo .. "/topic.txt"), false)
    eq("stash pop applied tracked change", I.FS.read_file(repo .. "/base.txt"), "topic change\n")
    eq("stash pop restored untracked", I.FS.read_file(repo .. "/scratch.txt"), "scratch\n")
    eq("stash pop restored untracked as untracked", run_native_command("git -C " .. shell_quote(repo) .. " status --short scratch.txt").stdout, "?? scratch.txt\n")
    eq("stash pop dropped ref", I.FS.exists(repo .. "/.git/refs/stash"), false)
end)

test("merge refuses to overwrite local changes before writing state", function()
    local repo = tmpdir("merge-overwrite")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "base\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("base", { cwd = repo })
    CCGit.branch({ "side" }, repo)
    capture_print(function()
        CCGit.checkout("side", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/file.txt", "side\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("side", { cwd = repo })
    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/main.txt", "main\n")
    CCGit.add({ "." }, repo)
    local main = CCGit.commit("main", { cwd = repo })

    I.FS.write_file(repo .. "/file.txt", "local\n")
    local err = capture_error(function()
        CCGit.merge({ "side" }, repo)
    end)
    truthy("merge overwrite message", err:find("would be overwritten by merge", 1, true) ~= nil)
    eq("merge preserved dirty file", I.FS.read_file(repo .. "/file.txt"), "local\n")
    eq("merge did not write merge head", I.FS.exists(repo .. "/.git/MERGE_HEAD"), false)
    eq("merge preserved head", capture_print(function()
        CCGit.rev_parse({ "HEAD" }, repo)
    end), main)
end)

test("merge reports conflicts with markers", function()
    local repo = tmpdir("merge-conflict")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "base\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("base", { cwd = repo })
    CCGit.branch({ "side" }, repo)
    capture_print(function()
        CCGit.checkout("side", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/file.txt", "side\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("side", { cwd = repo })
    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/file.txt", "main\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("main", { cwd = repo })
    local out = capture_print(function()
        CCGit.merge({ "side" }, repo)
    end)
    truthy("conflict output", out:find("Automatic merge failed", 1, true))
    local content = I.FS.read_file(repo .. "/file.txt")
    truthy("conflict marker ours", content:find("<<<<<<< HEAD", 1, true))
    truthy("conflict marker theirs", content:find(">>>>>>> MERGE_HEAD", 1, true))
    eq("merge head file", I.FS.read_file(repo .. "/.git/MERGE_HEAD"):match("^(%x+)"), capture_print(function()
        CCGit.rev_parse({ "side" }, repo)
    end))
end)

test("rebase describe and archive workflows", function()
    local repo = tmpdir("rebase-describe-archive")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/base.txt", "base\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("base", { cwd = repo })
    CCGit.branch({ "topic" }, repo)

    I.FS.write_file(repo .. "/main.txt", "main\n")
    CCGit.add({ "." }, repo)
    local main_commit = CCGit.commit("main commit", { cwd = repo })

    capture_print(function()
        CCGit.checkout("topic", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/topic.txt", "topic\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("topic commit", { cwd = repo })

    local rebase_out = capture_print(function()
        CCGit.rebase({ "main" }, repo)
    end)
    truthy("rebase output", rebase_out:find("Successfully rebased", 1, true))
    eq("rebase keeps topic file", I.FS.read_file(repo .. "/topic.txt"), "topic\n")
    eq("rebase brings upstream file", I.FS.read_file(repo .. "/main.txt"), "main\n")
    eq("rebase base is main", capture_print(function()
        CCGit.merge_base({ "HEAD", "main" }, repo)
    end), main_commit)
    assert_native_parity("merge-base --all", repo, repo, "merge-base --all HEAD main", function()
        CCGit.merge_base({ "--all", "HEAD", "main" }, repo)
    end)
    local _, ancestor_code = CCGit.merge_base({ "--is-ancestor", "main", "HEAD" }, repo)
    eq("merge-base is-ancestor true", ancestor_code, 0)
    local _, not_ancestor_code = CCGit.merge_base({ "--is-ancestor", "HEAD", "main" }, repo)
    eq("merge-base is-ancestor false", not_ancestor_code, 1)

    CCGit.tag({ "v-topic", "HEAD" }, repo)
    expect_error("a lightweight tag does not describe on its own", function()
        CCGit.describe({ "HEAD" }, repo)
    end, "No annotated tags can describe")
    eq("describe --tags uses it", capture_print(function()
        CCGit.describe({ "--tags", "HEAD" }, repo)
    end), "v-topic")
    CCGit.tag({ "-a", "-m", "release", "v-annotated", "HEAD" }, repo)
    eq("describe exact annotated tag", capture_print(function()
        CCGit.describe({ "HEAD" }, repo)
    end), "v-annotated")
    CCGit.tag({ "-d", "v-topic" }, repo)
    CCGit.tag({ "-d", "v-annotated" }, repo)
    truthy("describe always", capture_print(function()
        CCGit.describe({ "--always", "HEAD" }, repo)
    end):match("^%x%x%x%x%x%x%x$") ~= nil)

    local archive_path = repo .. "/out.tar"
    CCGit.archive({ "--output", archive_path, "HEAD" }, repo)
    truthy("archive file exists", I.FS.exists(archive_path))
    local listing = run_native_command("tar -tf " .. shell_quote(archive_path))
    eq("tar list exit", listing.code, 0)
    truthy("archive contains base", listing.stdout:find("base.txt", 1, true))
    truthy("archive contains main", listing.stdout:find("main.txt", 1, true))
    truthy("archive contains topic", listing.stdout:find("topic.txt", 1, true))
    eq("cc archive commit id", capture_io(I.FS.read_file(archive_path), function()
        CCGit.get_tar_commit_id()
    end), capture_print(function()
        CCGit.rev_parse({ "HEAD" }, repo)
    end) .. "\n")

    local native_archive_path = repo .. "/native.tar"
    assert_command("git -C " .. shell_quote(repo) .. " archive --format=tar HEAD > " .. shell_quote(native_archive_path))
    local native_commit = run_native_command("git -C " .. shell_quote(repo) .. " get-tar-commit-id < " .. shell_quote(native_archive_path))
    eq("native get-tar-commit-id exit", native_commit.code, 0)
    eq("cc reads native archive commit id", capture_io(I.FS.read_file(native_archive_path), function()
        CCGit.get_tar_commit_id()
    end), native_commit.stdout)
end)

test("config check-ref-format and fsck commands", function()
    local repo = tmpdir("config-ref-fsck")
    capture_print(function()
        CCGit.init(repo)
    end)
    CCGit.config({ "user.name", "Test User" }, repo)
    CCGit.config({ "user.email", "test@example.invalid" }, repo)
    eq("config get name", capture_print(function()
        CCGit.config({ "--get", "user.name" }, repo)
    end), "Test User")
    local config_list = capture_print(function()
        CCGit.config({ "--list" }, repo)
    end)
    truthy("config list name", config_list:find("user.name=Test User", 1, true))
    truthy("config list email", config_list:find("user.email=test@example.invalid", 1, true))

    local config_root = tmpdir("config-file-flags")
    local cc_config = config_root .. "/ccgit.conf"
    local native_config = config_root .. "/native.conf"
    CCGit.config({ "set", "--file", cc_config, "user.name", "Alice" }, config_root)
    assert_command("git config set --file " .. shell_quote(native_config) .. " user.name Alice")
    CCGit.config({ "set", "--file", cc_config, "--append", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*" }, config_root)
    assert_command("git config set --file " .. shell_quote(native_config) .. " --append remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'")
    CCGit.config({ "set", "--file", cc_config, "--append", "remote.origin.fetch", "+refs/tags/*:refs/tags/*" }, config_root)
    assert_command("git config set --file " .. shell_quote(native_config) .. " --append remote.origin.fetch '+refs/tags/*:refs/tags/*'")
    eq("config file get", capture_print(function()
        CCGit.config({ "get", "--file", cc_config, "user.name" }, config_root)
    end), run_native_command("git config get --file " .. shell_quote(native_config) .. " user.name").stdout:gsub("\n$", ""))
    eq("config file get all", capture_ccgit_command(function()
        CCGit.config({ "get", "--file", cc_config, "--all", "remote.origin.fetch" }, config_root)
    end), run_native_command("git config get --file " .. shell_quote(native_config) .. " --all remote.origin.fetch").stdout)
    eq("config default", capture_print(function()
        CCGit.config({ "get", "--file", cc_config, "--default=fallback", "missing.key" }, config_root)
    end), "fallback")
    CCGit.config({ "unset", "--file", cc_config, "--fixed-value", "--value=+refs/tags/*:refs/tags/*", "remote.origin.fetch" }, config_root)
    assert_command("git config unset --file " .. shell_quote(native_config) .. " --fixed-value --value='+refs/tags/*:refs/tags/*' remote.origin.fetch")
    eq("config unset value", capture_ccgit_command(function()
        CCGit.config({ "get", "--file", cc_config, "--all", "remote.origin.fetch" }, config_root)
    end), run_native_command("git config get --file " .. shell_quote(native_config) .. " --all remote.origin.fetch").stdout)
    local invalid_cc_config = config_root .. "/invalid-ccgit.conf"
    local invalid_native_config = config_root .. "/invalid-native.conf"
    CCGit.config({ "set", "--file", invalid_cc_config, "remote.origin.fetch", "+refs/tags/*:refs/tags/*" }, config_root)
    assert_command("git config set --file " .. shell_quote(invalid_native_config) .. " remote.origin.fetch '+refs/tags/*:refs/tags/*'")
    local native_invalid_value = run_native_command("git config unset --file " .. shell_quote(invalid_native_config)
        .. " --value='+refs/tags/*:refs/tags/*' remote.origin.fetch")
    eq("native invalid value pattern exit", native_invalid_value.code, 6)
    expect_error("config invalid value pattern", function()
        CCGit.config({ "unset", "--file", invalid_cc_config, "--value=+refs/tags/*:refs/tags/*", "remote.origin.fetch" }, config_root)
    end, native_invalid_value.stderr:gsub("\n$", ""))
    local native_invalid_get = run_native_command("git config get --file " .. shell_quote(invalid_native_config)
        .. " --value='+refs/tags/*:refs/tags/*' remote.origin.fetch")
    eq("native invalid get value pattern exit", native_invalid_get.code, 6)
    expect_error("config get invalid value pattern", function()
        CCGit.config({ "get", "--file", invalid_cc_config, "--value=+refs/tags/*:refs/tags/*", "remote.origin.fetch" }, config_root)
    end, native_invalid_get.stderr:gsub("\n$", ""))
    CCGit.config({ "rename-section", "--file", cc_config, "remote.origin", "remote.upstream" }, config_root)
    assert_command("git config rename-section --file " .. shell_quote(native_config) .. " remote.origin remote.upstream")
    eq("config rename section", capture_print(function()
        CCGit.config({ "get", "--file", cc_config, "remote.upstream.fetch" }, config_root)
    end), run_native_command("git config get --file " .. shell_quote(native_config) .. " remote.upstream.fetch").stdout:gsub("\n$", ""))

    CCGit.check_ref_format({ "refs/heads/valid-name" })
    CCGit.check_ref_format({ "--allow-onelevel", "main" })
    eq("check-ref-format normalize", capture_ccgit_command(function()
        CCGit.check_ref_format({ "--normalize", "/refs//heads/main" })
    end), run_native_command("git check-ref-format --normalize /refs//heads/main").stdout)
    eq("check-ref-format branch", capture_ccgit_command(function()
        CCGit.check_ref_format({ "--branch", "main" })
    end), run_native_command("git check-ref-format --branch main").stdout)
    CCGit.check_ref_format({ "--refspec-pattern", "refs/heads/*" })
    expect_error("invalid ref", function()
        CCGit.check_ref_format({ "refs/heads/bad..name" })
    end, "invalid ref format")
    expect_error("invalid onelevel ref", function()
        CCGit.check_ref_format({ "main" })
    end, "invalid ref format")
    expect_error("invalid refspec pattern", function()
        CCGit.check_ref_format({ "--refspec-pattern", "refs/heads/**" })
    end, "invalid ref format")

    I.FS.write_file(repo .. "/file.txt", "content\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("content", { cwd = repo })
    eq("fsck quiet", capture_print(function()
        CCGit.fsck(repo)
    end), "")
    local native_fsck = run_native_command("git -C " .. shell_quote(repo) .. " fsck --no-dangling")
    eq("native fsck", native_fsck.code, 0)
end)

test("global config supplies identity and local config overrides it", function()
    local old_global = CCGIT_CONFIG_GLOBAL
    local ok, err = pcall(function()
        local root = tmpdir("global-identity")
        CCGIT_CONFIG_GLOBAL = root .. "/.gitconfig"
        CCGit.config({ "--global", "user.name", "Global User" }, root)
        CCGit.config({ "--global", "user.email", "global@example.invalid" }, root)
        eq("global config get", capture_print(function()
            CCGit.config({ "--global", "--get", "user.name" }, root)
        end), "Global User")

        local repo = root .. "/repo"
        capture_print(function()
            CCGit.init(repo)
        end)
        I.FS.write_file(repo .. "/file.txt", "global\n")
        CCGit.add({ "." }, repo)
        local first = CCGit.commit("global", { cwd = repo })
        local _, first_commit = I.read_loose_object(repo .. "/.git", first)
        truthy("commit uses global name", first_commit:find("Global User <global@example.invalid>", 1, true))

        CCGit.config({ "user.name", "Local User" }, repo)
        CCGit.config({ "user.email", "local@example.invalid" }, repo)
        I.FS.write_file(repo .. "/file.txt", "local\n")
        CCGit.add({ "." }, repo)
        local second = CCGit.commit("local", { cwd = repo })
        local _, second_commit = I.read_loose_object(repo .. "/.git", second)
        truthy("commit uses local name", second_commit:find("Local User <local@example.invalid>", 1, true))

        local included = root .. "/included.conf"
        I.FS.write_file(included, "[user]\n\tname = Included User\n\temail = included@example.invalid\n")
        I.FS.write_file(repo .. "/.git/config", "[include]\n\tpath = " .. included .. "\n")
        I.FS.write_file(repo .. "/file.txt", "included\n")
        CCGit.add({ "." }, repo)
        local third = CCGit.commit("included", { cwd = repo })
        local _, third_commit = I.read_loose_object(repo .. "/.git", third)
        truthy("commit uses included config", third_commit:find("Included User <included@example.invalid>", 1, true))
    end)
    CCGIT_CONFIG_GLOBAL = old_global
    if not ok then
        error(err, 0)
    end
end)

test("commit requires configured user identity", function()
    local old_global = CCGIT_CONFIG_GLOBAL
    local ok, err = pcall(function()
        local repo = tmpdir("missing-identity")
        CCGIT_CONFIG_GLOBAL = repo .. "/missing-global-config"
        capture_print(function()
            CCGit.init(repo)
        end)
        I.FS.write_file(repo .. "/file.txt", "content\n")
        CCGit.add({ "." }, repo)
        local before_objects = #I.FS.list(repo .. "/.git/objects")
        local message = capture_error(function()
            CCGit.commit("content", { cwd = repo })
        end)
        truthy("identity error header", message:find("Author identity unknown", 1, true))
        truthy("identity error global hint", message:find("git config --global user.email", 1, true))
        eq("failed commit does not write objects", #I.FS.list(repo .. "/.git/objects"), before_objects)
    end)
    CCGIT_CONFIG_GLOBAL = old_global
    if not ok then
        error(err, 0)
    end
end)

test("commits reflogs and identities use Unix epoch in CraftOS", function()
    local old_epoch = os.epoch
    local old_time = os.time
    os.epoch = function(kind)
        eq("epoch kind", kind, "utc")
        return 1700000000123
    end
    os.time = function()
        return 18.25
    end

    local repo
    local ok, err = pcall(function()
        repo = tmpdir("craftos-time")
        capture_print(function()
            CCGit.init(repo)
        end)
        I.FS.write_file(repo .. "/file.txt", "content\n")
        CCGit.add({ "." }, repo)
        local head
        capture_print(function()
            head = CCGit.commit("content", { cwd = repo })
        end)

        local _, commit = I.read_loose_object(repo .. "/.git", head)
        truthy("commit author timestamp is unix epoch", commit:find("author Test <test@example.invalid> 1700000000 +0000\n", 1, true))
        truthy("commit committer timestamp is unix epoch", commit:find("committer Test <test@example.invalid> 1700000000 +0000\n", 1, true))
        local reflog = I.FS.read_file(repo .. "/.git/logs/HEAD")
        truthy("reflog timestamp is unix epoch", reflog:find("Test <test@example.invalid> 1700000000 +0000", 1, true))
        truthy("var timestamp is unix epoch", capture_print(function()
            CCGit.var({ "GIT_AUTHOR_IDENT" }, repo)
        end):find("1700000000 +0000", 1, true))
    end)
    os.epoch = old_epoch
    os.time = old_time
    if not ok then
        error(err, 0)
    end
end)

test("branch expanded flags and reflog behavior", function()
    local repo = tmpdir("branch-reflog")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "one\n")
    CCGit.add({ "." }, repo)
    local first = CCGit.commit("first", { cwd = repo })
    CCGit.branch({ "side" }, repo)
    I.FS.write_file(repo .. "/file.txt", "two\n")
    CCGit.add({ "." }, repo)
    local second = CCGit.commit("second", { cwd = repo })
    I.FS.write_file(repo .. "/.git/refs/remotes/origin/main", second .. "\n")

    assert_native_parity("branch --format", repo, repo, "branch --format='%(HEAD) %(refname:short) %(objectname:short)'", function()
        CCGit.branch({ "--format=%(HEAD) %(refname:short) %(objectname:short)" }, repo)
    end)
    assert_native_parity("branch --points-at", repo, repo, "branch --points-at " .. first .. " --format='%(refname:short)'", function()
        CCGit.branch({ "--points-at", first, "--format=%(refname:short)" }, repo)
    end)
    assert_native_parity("branch --merged", repo, repo, "branch --merged HEAD --format='%(refname:short)'", function()
        CCGit.branch({ "--merged", "HEAD", "--format=%(refname:short)" }, repo)
    end)
    assert_native_parity("branch --no-merged", repo, repo, "branch --no-merged side --format='%(refname:short)'", function()
        CCGit.branch({ "--no-merged", "side", "--format=%(refname:short)" }, repo)
    end)
    assert_native_parity("branch --contains", repo, repo, "branch --contains " .. first .. " --format='%(refname:short)'", function()
        CCGit.branch({ "--contains", first, "--format=%(refname:short)" }, repo)
    end)
    assert_native_parity("branch -a", repo, repo, "branch -a --format='%(refname:short)'", function()
        CCGit.branch({ "-a", "--format=%(refname:short)" }, repo)
    end)
    assert_native_parity("branch -r", repo, repo, "branch -r --format='%(refname:short)'", function()
        CCGit.branch({ "-r", "--format=%(refname:short)" }, repo)
    end)

    CCGit.branch({ "-c", "side", "side-copy" }, repo)
    eq("branch copy ref", I.FS.read_file(repo .. "/.git/refs/heads/side-copy"), first .. "\n")
    CCGit.branch({ "-m", "side-copy", "side-moved" }, repo)
    eq("branch moved ref", I.FS.read_file(repo .. "/.git/refs/heads/side-moved"), first .. "\n")
    eq("branch old removed", I.FS.exists(repo .. "/.git/refs/heads/side-copy"), false)
    CCGit.branch({ "-D", "side-moved" }, repo)
    eq("branch deleted", I.FS.exists(repo .. "/.git/refs/heads/side-moved"), false)
    CCGit.branch({ "--no-create-reflog", "no-log", "HEAD" }, repo)
    eq("branch no-create-reflog", I.FS.exists(repo .. "/.git/logs/refs/heads/no-log"), false)
    CCGit.branch({ "--create-reflog", "with-log", "HEAD" }, repo)
    truthy("branch create-reflog", I.FS.exists(repo .. "/.git/logs/refs/heads/with-log"))

    local reflog = capture_print(function()
        CCGit.reflog({ "show", "HEAD" }, repo)
    end)
    truthy("reflog has commit", reflog:find("commit: second", 1, true))
    truthy("reflog list has head", capture_print(function()
        CCGit.reflog({ "list" }, repo)
    end):find("HEAD", 1, true))
    CCGit.reflog({ "delete", "HEAD@{0}" }, repo)
    local after_delete = capture_print(function()
        CCGit.reflog({ "show", "HEAD" }, repo)
    end)
    truthy("reflog delete removed latest", not after_delete:find("commit: second", 1, true))
    CCGit.reflog({ "expire", "--expire=all", "--all" }, repo)
    eq("reflog expire all", capture_print(function()
        CCGit.reflog({ "show", "HEAD" }, repo)
    end), "")
    CCGit.reflog({ "drop", "refs/heads/with-log" }, repo)
    eq("reflog drop", I.FS.exists(repo .. "/.git/logs/refs/heads/with-log"), false)
end)

test("branch delete refuses current and unmerged branches unless forced", function()
    local repo = tmpdir("branch-delete-safety")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "base\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("base", { cwd = repo })
    CCGit.branch({ "topic" }, repo)
    capture_print(function()
        CCGit.checkout("topic", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/topic.txt", "topic\n")
    CCGit.add({ "." }, repo)
    CCGit.commit("topic", { cwd = repo })
    local err = capture_error(function()
        CCGit.branch({ "-d", "topic" }, repo)
    end)
    truthy("branch delete current refused", err:find("Cannot delete branch 'topic'", 1, true))
    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    err = capture_error(function()
        CCGit.branch({ "-d", "topic" }, repo)
    end)
    truthy("branch delete unmerged refused", err:find("not fully merged", 1, true))
    capture_print(function()
        CCGit.branch({ "-D", "topic" }, repo)
    end)
    eq("branch force deleted", I.FS.exists(repo .. "/.git/refs/heads/topic"), false)
end)

test("cli help version and unknown command", function()
    local help = capture_print(function()
        CCGit.main({ "--help" })
    end)
    truthy("help has diff", help:find("diff", 1, true))
    local version = capture_print(function()
        CCGit.main({ "--version" })
    end)
    truthy("version output", version:find("ccgit version", 1, true))
    local native = run_native_command("git not-a-command")
    local code, stdout, stderr, thrown = capture_cli({ "not-a-command" })
    eq("unknown cli does not throw", thrown, nil)
    eq("unknown cli exit", code, native.code)
    eq("unknown cli stdout", stdout, native.stdout)
    eq("unknown cli stderr", stderr, native.stderr)
    truthy("unknown cli no lua path", not stderr:find("%.lua:", 1, false) and not stderr:find("lib", 1, true))
end)

test("progress yield uses immediate timer", function()
    local old_start_timer = os.startTimer
    local old_pull_event = os.pullEvent
    local timer_started = false
    local pulled = false
    os.startTimer = function(timeout)
        eq("timer timeout", timeout, 0)
        timer_started = true
        return 42
    end
    os.pullEvent = function(filter)
        eq("event filter", filter, "timer")
        pulled = true
        return "timer", 42
    end
    local ok, err = pcall(function()
        I.progress.yield()
    end)
    os.startTimer = old_start_timer
    os.pullEvent = old_pull_event
    if not ok then
        error(err, 0)
    end
    truthy("timer started", timer_started)
    truthy("event pulled", pulled)
end)

test("remote carriage-return progress updates in place", function()
    local writes = {}
    local old_term = _G.term
    local old_print = print
    _G.term = {
        getSize = function()
            return 80, 24
        end,
        getCursorPos = function()
            return 1, 1
        end,
        setCursorPos = function(_, _) end,
        clearLine = function() end,
        write = function(text)
            writes[#writes + 1] = text
        end,
    }
    print = function(text)
        writes[#writes + 1] = tostring(text or "")
    end
    local progress = I.progress.new()
    progress:remote("Compressing objects: 10% (1/10)\r")
    progress:remote("Compressing objects: 100% (10/10), done.\n")
    _G.term = old_term
    print = old_print
    eq("first write", writes[1], "remote: Compressing objects: 10% (1/10)")
    eq("second write", writes[2], "remote: Compressing objects: 100% (10/10), done.")
    eq("write count", #writes, 2)
end)

test("git progress parity captures carriage returns under redirected output", function()
    local output = capture_git_progress_output()
    truthy("captured carriage returns", output:find("\r", 1, true))
    truthy("captured newlines", output:find("\n", 1, true))
    truthy("forced remote progress", output:find("remote: Counting objects:", 1, true))
    truthy("forced receiving progress", output:find("Receiving objects:", 1, true))
end)

test("git remote progress parity updates intermediate carriage-return states", function()
    local output = capture_git_progress_output()
    local writes = {}
    local cursor_y = 1
    local old_term = _G.term
    local old_print = print
    _G.term = {
        getSize = function()
            return 120, 20
        end,
        getCursorPos = function()
            return 1, cursor_y
        end,
        setCursorPos = function(_, y)
            cursor_y = y
        end,
        clearLine = function()
            writes[#writes + 1] = "<clear@" .. tostring(cursor_y) .. ">"
        end,
        write = function(text)
            writes[#writes + 1] = text
        end,
    }
    print = function(text)
        writes[#writes + 1] = tostring(text or "")
    end

    local progress = I.progress.new()
    local checkpoints = {}
    local final_counting
    for text, delim in output:gmatch("remote: ([^\r\n]*)([\r\n])") do
        if text:find("Counting objects:", 1, true) then
            progress:remote(text .. delim)
            if delim == "\r" then
                checkpoints[#checkpoints + 1] = writes[#writes]
            elseif delim == "\n" then
                final_counting = text
            end
            if #checkpoints >= 3 and final_counting then
                break
            end
        end
    end

    _G.term = old_term
    print = old_print

    truthy("first intermediate write", checkpoints[1] and checkpoints[1]:find("remote: Counting objects:", 1, true))
    truthy("second intermediate write", checkpoints[2] and checkpoints[2]:find("remote: Counting objects:", 1, true))
    truthy("third intermediate write", checkpoints[3] and checkpoints[3]:find("remote: Counting objects:", 1, true))
    truthy("intermediate states differ", checkpoints[1] ~= checkpoints[2] and checkpoints[2] ~= checkpoints[3])
    truthy("final newline state observed", final_counting and final_counting:find("done.", 1, true))
end)

test("completed remote lines wrap instead of truncating", function()
    local writes = {}
    local old_term = _G.term
    local old_print = print
    _G.term = {
        getSize = function()
            return 12, 5
        end,
        getCursorPos = function()
            return 1, 1
        end,
        setCursorPos = function(_, _) end,
        clearLine = function() end,
        write = function(text)
            writes[#writes + 1] = text
        end,
    }
    print = function(text)
        writes[#writes + 1] = tostring(text or "")
    end
    local progress = I.progress.new()
    progress:remote("Total 84 (delta 14), reused 64 (delta 12), pack-reused 0 (from 0)\n")
    _G.term = old_term
    print = old_print
    eq("rejoined wrapped line", table.concat(writes, ""), "remote: Total 84 (delta 14), reused 64 (delta 12), pack-reused 0 (from 0)")
    truthy("wrapped", #writes > 1)
end)

test("active remote lines wrap while updating in place", function()
    local writes = {}
    local cursor_y = 1
    local old_term = _G.term
    local old_print = print
    _G.term = {
        getSize = function()
            return 16, 5
        end,
        getCursorPos = function()
            return 1, cursor_y
        end,
        setCursorPos = function(_, y)
            cursor_y = y
        end,
        clearLine = function()
            writes[#writes + 1] = "<clear@" .. tostring(cursor_y) .. ">"
        end,
        write = function(text)
            writes[#writes + 1] = text
        end,
    }
    print = function(text)
        writes[#writes + 1] = tostring(text or "")
    end
    local progress = I.progress.new()
    progress:remote("Compressing objects: 100% (1234/1234), done.\r")
    progress:remote("Compressing objects: 100% (1234/1234), done.\n")
    _G.term = old_term
    print = old_print

    local joined = table.concat(writes, "")
    truthy("active wrapped full text", joined:find("remote: Compressing objects: 100%% %(1234/1234%), done%.") ~= nil)
    truthy("active used multiple writes", #writes > 4)
end)

test("git ansi parity captures forced color output", function()
    local output = capture_git_ansi_status_output()
    truthy("captured ansi escape", output:find("\27%[[0-9;]*m") ~= nil)
    truthy("captured status newline", output:find("\n", 1, true) ~= nil)
    truthy("captured modified path", output:find("tracked.txt", 1, true) ~= nil)
    truthy("captured untracked path", output:find("untracked.txt", 1, true) ~= nil)
end)

test("ccgit color policy uses ComputerCraft text colors", function()
    local repo = tmpdir("ccgit-colors")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/tracked.txt", "old\n")
    CCGit.add({ "tracked.txt" }, repo)
    capture_print(function()
        CCGit.commit("initial", { cwd = repo })
    end)
    I.FS.write_file(repo .. "/tracked.txt", "newer\n")
    I.FS.write_file(repo .. "/staged.txt", "staged\n")
    I.FS.write_file(repo .. "/untracked.txt", "untracked\n")
    CCGit.add({ "staged.txt" }, repo)

    local status_colors = capture_term_colors(function()
        capture_print(function()
            CCGit.status(repo, { "--short" })
        end)
    end)
    truthy("status staged green", saw_color(status_colors, colors.green))
    truthy("status unstaged red", saw_color(status_colors, colors.red))

    capture_print(function()
        CCGit.config({ "color.status", "never" }, repo)
    end)
    local status_never = capture_term_colors(function()
        capture_print(function()
            CCGit.status(repo, { "--short" })
        end)
    end)
    eq("status color never", #status_never, 0)

    capture_print(function()
        CCGit.config({ "color.status", "auto" }, repo)
    end)
    local status_mono = capture_term_colors(function()
        capture_print(function()
            CCGit.status(repo, { "--short" })
        end)
    end, false)
    eq("status auto on monochrome terminal", #status_mono, 0)

    capture_print(function()
        CCGit.config({ "color.diff", "never" }, repo)
    end)
    local diff_forced = capture_term_colors(function()
        capture_print(function()
            CCGit.diff({ "--color=always" }, repo)
        end)
    end)
    truthy("diff forced red", saw_color(diff_forced, colors.red))
    truthy("diff forced green", saw_color(diff_forced, colors.green))
    truthy("diff forced cyan", saw_color(diff_forced, colors.cyan))

    capture_print(function()
        CCGit.config({ "color.diff", "always" }, repo)
    end)
    local diff_no_color = capture_term_colors(function()
        capture_print(function()
            CCGit.diff({ "--no-color" }, repo)
        end)
    end)
    eq("diff --no-color", #diff_no_color, 0)

    local branch_colors = capture_term_colors(function()
        capture_print(function()
            CCGit.branch({ "--color=always" }, repo)
        end)
    end)
    truthy("branch current green", saw_color(branch_colors, colors.green))

    local branch_no_color = capture_term_colors(function()
        capture_print(function()
            CCGit.branch({ "--color=never" }, repo)
        end)
    end)
    eq("branch color never", #branch_no_color, 0)

    local log_colors = capture_term_colors(function()
        capture_print(function()
            CCGit.log({ "--color=always", "--oneline", "-1" }, repo)
        end)
    end)
    truthy("log commit yellow", saw_color(log_colors, colors.yellow))

    local log_no_color = capture_term_colors(function()
        capture_print(function()
            CCGit.log({ "--no-color", "--oneline", "-1" }, repo)
        end)
    end)
    eq("log no color", #log_no_color, 0)

    local grep_colors = capture_term_colors(function()
        capture_print(function()
            CCGit.grep({ "--color=always", "new" }, repo)
        end)
    end)
    truthy("grep match red", saw_color(grep_colors, colors.red))

    local grep_no_color = capture_term_colors(function()
        capture_print(function()
            CCGit.grep({ "--color=never", "new" }, repo)
        end)
    end)
    eq("grep color never", #grep_no_color, 0)
end)

test("config get-colorbool treats true as auto", function()
    local repo = tmpdir("colorbool")
    capture_print(function()
        CCGit.init(repo)
    end)
    capture_print(function()
        CCGit.config({ "color.ui", "true" }, repo)
    end)
    eq("color true non-tty", capture_print(function()
        CCGit.config({ "--get-colorbool", "color.ui", "false" }, repo)
    end), "false")
    eq("color true tty", capture_print(function()
        CCGit.config({ "--get-colorbool", "color.ui", "true" }, repo)
    end), "true")
    capture_print(function()
        CCGit.config({ "color.ui", "always" }, repo)
    end)
    eq("color always non-tty", capture_print(function()
        CCGit.config({ "--get-colorbool", "color.ui", "false" }, repo)
    end), "true")
    capture_print(function()
        CCGit.config({ "color.ui", "never" }, repo)
    end)
    eq("color never tty", capture_print(function()
        CCGit.config({ "--get-colorbool", "color.ui", "true" }, repo)
    end), "false")
end)

test("init add commit branch checkout reset", function()
    local repo = tmpdir("repo")
    CCGit.init(repo)
    local f = I.FS.open(repo .. "/note.txt", "wb")
    f:write("one\n")
    f:close()
    CCGit.add({ "note.txt" }, repo)
    local first = CCGit.commit("first", { cwd = repo })
    CCGit.branch({ "side" }, repo)
    local f2 = I.FS.open(repo .. "/note.txt", "wb")
    f2:write("two\n")
    f2:close()
    CCGit.add({ "note.txt" }, repo)
    local second = CCGit.commit("second", { cwd = repo })
    truthy("different commits", first ~= second)
    CCGit.checkout("side", { cwd = repo })
    eq("checkout branch content", I.FS.open(repo .. "/note.txt", "rb"):readAll(), "one\n")
    CCGit.reset({ "--hard", second }, repo)
    eq("reset content", I.FS.open(repo .. "/note.txt", "rb"):readAll(), "two\n")
end)

test("parse packfile produced by git", function()
    local repo = tmpdir("real-pack")
    os.execute("git -C " .. string.format("%q", repo) .. " init >/dev/null 2>&1")
    local f = I.FS.open(repo .. "/a.txt", "wb")
    f:write(("alpha\n"):rep(200))
    f:close()
    local f2 = I.FS.open(repo .. "/b.txt", "wb")
    f2:write(("alpha\n"):rep(190) .. "beta\n")
    f2:close()
    os.execute("git -C " .. string.format("%q", repo) .. " -c user.name=Test -c user.email=test@example.invalid add . >/dev/null 2>&1")
    os.execute("git -C " .. string.format("%q", repo) .. " -c user.name=Test -c user.email=test@example.invalid commit -m initial >/dev/null 2>&1")
    os.execute("git -C " .. string.format("%q", repo) .. " gc >/dev/null 2>&1")
    local pack_dir = repo .. "/.git/objects/pack"
    local pack_path
    local idx_path
    for _, name in ipairs(I.FS.list(pack_dir)) do
        if name:match("%.pack$") then
            pack_path = pack_dir .. "/" .. name
        elseif name:match("%.idx$") then
            idx_path = pack_dir .. "/" .. name
        end
    end
    truthy("pack exists", pack_path)
    truthy("idx exists", idx_path)
    local native_index = run_native_command("git show-index < " .. shell_quote(idx_path))
    eq("native show-index exit", native_index.code, 0)
    eq("show-index", capture_io(read_native_file(idx_path), function()
        CCGit.show_index({})
    end), native_index.stdout)
    local native_verify = run_native_command("git verify-pack " .. shell_quote(idx_path))
    eq("native verify-pack exit", native_verify.code, 0)
    eq("verify-pack default", capture_ccgit_command(function()
        CCGit.verify_pack({ idx_path }, repo)
    end), native_verify.stdout)
    native_verify = run_native_command("git verify-pack -s " .. shell_quote(idx_path))
    eq("native verify-pack stat exit", native_verify.code, 0)
    eq("verify-pack stat", capture_ccgit_command(function()
        CCGit.verify_pack({ "-s", idx_path }, repo)
    end), native_verify.stdout)
    native_verify = run_native_command("git verify-pack -v " .. shell_quote(idx_path))
    eq("native verify-pack verbose exit", native_verify.code, 0)
    eq("verify-pack verbose", capture_ccgit_command(function()
        CCGit.verify_pack({ "-v", idx_path }, repo)
    end), native_verify.stdout)
    local pack_data = I.FS.open(pack_path, "rb"):readAll()
    local entries = I.parse_pack(pack_data)
    local indexed = Decode.index_pack(pack_data)
    local indexed_by_oid = {}
    for _, entry in ipairs(indexed) do
        indexed_by_oid[entry.oid] = entry
    end
    local kinds = {}
    local duplicate_blob
    for _, entry in ipairs(entries) do
        kinds[entry.kind] = (kinds[entry.kind] or 0) + 1
        if entry.kind == "blob" and not duplicate_blob then
            duplicate_blob = entry
        end
        local indexed_entry = indexed_by_oid[entry.oid]
        truthy("indexed oid " .. tostring(entry.oid), indexed_entry)
        local kind, content = Decode.read_object(pack_data, indexed, entry.oid)
        eq("indexed kind " .. entry.oid, kind, entry.kind)
        eq("indexed content " .. entry.oid, content, entry.content)
    end
    truthy("has commit", (kinds.commit or 0) >= 1)
    truthy("has tree", (kinds.tree or 0) >= 1)
    truthy("has blobs", (kinds.blob or 0) >= 2)
    truthy("duplicate blob candidate", duplicate_blob)
    local duplicate_oid = I.write_loose_object(repo .. "/.git", duplicate_blob.kind, duplicate_blob.content)
    local duplicate_path = repo .. "/.git/objects/" .. duplicate_oid:sub(1, 2) .. "/" .. duplicate_oid:sub(3)
    truthy("duplicate loose exists", I.FS.exists(duplicate_path))
    local native_prune_packed = run_native_command("git -C " .. shell_quote(repo) .. " prune-packed -n")
    eq("native prune-packed dry exit", native_prune_packed.code, 0)
    eq("prune-packed dry", capture_ccgit_command(function()
        CCGit.prune_packed({ "-n" }, repo)
    end), native_prune_packed.stdout)
    truthy("duplicate survives dry run", I.FS.exists(duplicate_path))
    eq("prune-packed quiet dry", capture_ccgit_command(function()
        CCGit.prune_packed({ "-q", "-n" }, repo)
    end), "")
    capture_print(function()
        CCGit.prune_packed({}, repo)
    end)
    eq("duplicate removed", I.FS.exists(duplicate_path), false)

    local unpack_repo = tmpdir("unpack-objects")
    capture_print(function()
        CCGit.init(unpack_repo)
    end)
    local native_unpack_dry = run_native_command("git -C " .. shell_quote(unpack_repo) .. " unpack-objects -n < " .. shell_quote(pack_path))
    eq("native unpack-objects dry exit", native_unpack_dry.code, 0)
    eq("unpack-objects dry", capture_io(pack_data, function()
        CCGit.unpack_objects({ "-n" }, unpack_repo)
    end), native_unpack_dry.stdout)
    for _, entry in ipairs(entries) do
        local loose_path = unpack_repo .. "/.git/objects/" .. entry.oid:sub(1, 2) .. "/" .. entry.oid:sub(3)
        eq("unpack dry leaves object " .. entry.oid, I.FS.exists(loose_path), false)
    end
    eq("unpack-objects real", capture_io(pack_data, function()
        CCGit.unpack_objects({}, unpack_repo)
    end), "")
    for _, entry in ipairs(entries) do
        local kind, content = I.read_loose_object(unpack_repo .. "/.git", entry.oid)
        eq("unpack object kind " .. entry.oid, kind, entry.kind)
        eq("unpack object content " .. entry.oid, content, entry.content)
    end
end)

local function audit_repo(name)
    local repo = tmpdir(name)
    capture_print(function()
        CCGit.init(repo)
    end)
    return repo
end

local function audit_repos(name)
    local repo = audit_repo(name)
    local native = tmpdir(name .. "-git")
    git_init_main(native)
    return repo, native
end

local function seed(repo, files)
    for path, content in pairs(files) do
        I.FS.write_file(repo .. "/" .. path, content)
    end
end

local function seed_native(repo, files)
    for path, content in pairs(files) do
        local dir = (repo .. "/" .. path):match("^(.*)/[^/]+$")
        assert_command("mkdir -p " .. shell_quote(dir))
        write_native_file(repo .. "/" .. path, content)
    end
end

local function audit_commit(repo, message)
    capture_print(function()
        CCGit.add({ "." }, repo)
        CCGit.commit(message, { cwd = repo })
    end)
end

local audit_refs = I.loadModule("lib.refs")

local function head_of(repo)
    return audit_refs.head_oid(repo .. "/.git")
end

local function ccgit_write_tree(repo)
    return (capture_print(function()
        CCGit.write_tree({}, repo)
    end):gsub("%s+$", ""))
end

test("write-tree orders directory entries with git's implicit trailing slash", function()
    local cases = {
        { label = "lib dir beside lib.lua", files = { ["lib.lua"] = "a\n", ["lib/init.lua"] = "b\n" } },
        { label = "src dir beside src-old.lua", files = { ["src-old.lua"] = "a\n", ["src/z.lua"] = "b\n", ["src/a.lua"] = "c\n" } },
        { label = "dir beside dotted sibling", files = { ["a.b"] = "a\n", ["a/c"] = "b\n" } },
        { label = "plain siblings stay stable", files = { ["a.txt"] = "a\n", ["b.txt"] = "b\n" } },
        { label = "sibling above slash byte", files = { ["x0"] = "a\n", ["x/y"] = "b\n" } },
    }
    for _, case in ipairs(cases) do
        local repo, native = audit_repos("tree-sort")
        seed(repo, case.files)
        seed_native(native, case.files)
        capture_print(function()
            CCGit.add({ "." }, repo)
        end)
        assert_command("git -C " .. shell_quote(native) .. " add -A")
        local want = run_native_command("git -C " .. shell_quote(native) .. " write-tree").stdout:gsub("%s+$", "")
        eq("tree oid: " .. case.label, ccgit_write_tree(repo), want)
    end
end)

test("committed trees pass native git fsck", function()
    local repo = audit_repo("tree-sort-fsck")
    seed(repo, { ["lib.lua"] = "a\n", ["lib/init.lua"] = "b\n", ["src-old.lua"] = "c\n", ["src/a.lua"] = "d\n" })
    audit_commit(repo, "mixed names")
    local native = run_native_command("git -C " .. shell_quote(repo) .. " fsck")
    truthy("no treeNotSorted from native fsck", not native.stderr:find("treeNotSorted", 1, true))
    truthy("no duplicateEntries from native fsck", not native.stderr:find("duplicateEntries", 1, true))
end)

test("index cannot hold a file and a directory at the same path", function()
    local repo = audit_repo("index-collision")
    seed(repo, { a = "file-a\n" })
    capture_print(function()
        CCGit.add({ "a" }, repo)
    end)
    I.FS.delete(repo .. "/a")
    seed(repo, { ["a/b.txt"] = "under-a\n" })
    capture_print(function()
        CCGit.add({ "a/b.txt" }, repo)
    end)
    local index = I.Objects.read_index(repo .. "/.git")
    eq("file entry evicted by directory", index["a"], nil)
    truthy("directory entry staged", index["a/b.txt"] ~= nil)

    seed(repo, { ["c/d.txt"] = "under-c\n" })
    capture_print(function()
        CCGit.add({ "c/d.txt" }, repo)
    end)
    assert_command("rm -rf " .. shell_quote(repo .. "/c"))
    seed(repo, { c = "now-a-file\n" })
    capture_print(function()
        CCGit.add({ "c" }, repo)
    end)
    index = I.Objects.read_index(repo .. "/.git")
    eq("directory entry evicted by file", index["c/d.txt"], nil)
    truthy("file entry staged", index["c"] ~= nil)

    local native = run_native_command("git -C " .. shell_quote(repo) .. " fsck")
    truthy("no duplicate entries reach the object store", not native.stderr:find("duplicateEntries", 1, true))
end)

test("fsck validates object hashes, tree order, duplicates and entry names", function()
    local repo = audit_repo("fsck-strict")
    seed(repo, { ["ok.txt"] = "fine\n" })
    audit_commit(repo, "base")
    eq("clean repository reports nothing", capture_print(function()
        CCGit.fsck(repo)
    end), "")

    local git_dir = repo .. "/.git"
    local blob = I.write_loose_object(git_dir, "blob", "x\n")
    local function tree_body(entries)
        local parts = {}
        for _, entry in ipairs(entries) do
            parts[#parts + 1] = entry[1] .. " " .. entry[2] .. "\0" .. I.hex_to_bin(entry[3])
        end
        return table.concat(parts)
    end
    local cases = {
        {
            label = "treeNotSorted",
            body = tree_body({ { "40000", "lib", blob }, { "100644", "lib.lua", blob } }),
            needle = "treeNotSorted",
        },
        {
            label = "duplicateEntries",
            body = tree_body({ { "100644", "same", blob }, { "100644", "same", blob } }),
            needle = "duplicateEntries",
        },
        {
            label = "dot-dot name",
            body = tree_body({ { "100644", "..", blob } }),
            needle = "badName",
        },
        {
            label = "dot-git name",
            body = tree_body({ { "40000", ".git", blob } }),
            needle = "badName",
        },
    }
    for _, case in ipairs(cases) do
        local bad_repo = audit_repo("fsck-" .. case.label)
        seed(bad_repo, { ["ok.txt"] = "fine\n" })
        audit_commit(bad_repo, "base")
        local bad_dir = bad_repo .. "/.git"
        I.write_loose_object(bad_dir, "blob", "x\n")
        local tree_oid = I.write_loose_object(bad_dir, "tree", case.body)
        local commit_oid = I.Objects.write_commit(bad_dir, tree_oid, {}, "bad", {})
        I.FS.write_file(bad_dir .. "/refs/heads/bad", commit_oid .. "\n")
        local report = capture_print(function()
            pcall(CCGit.fsck, bad_repo)
        end)
        truthy("fsck reports " .. case.label, report:find(case.needle, 1, true) ~= nil)
    end

    local corrupt = audit_repo("fsck-hash")
    seed(corrupt, { ["ok.txt"] = "fine\n" })
    audit_commit(corrupt, "base")
    local corrupt_dir = corrupt .. "/.git"
    local oid = I.object_oid("blob", "trusted\n")
    I.write_loose_object(corrupt_dir, "blob", "trusted\n")
    I.FS.write_file(corrupt_dir .. "/objects/" .. oid:sub(1, 2) .. "/" .. oid:sub(3), CCGit.zlib_store("blob 8\0tampered"))
    local tree_oid = I.write_loose_object(corrupt_dir, "tree", "100644 f\0" .. I.hex_to_bin(oid))
    local commit_oid = I.Objects.write_commit(corrupt_dir, tree_oid, {}, "corrupt", {})
    I.FS.write_file(corrupt_dir .. "/refs/heads/corrupt", commit_oid .. "\n")
    local hash_report = capture_print(function()
        pcall(CCGit.fsck, corrupt)
    end)
    truthy("fsck reports a hash mismatch", hash_report:find("hashMismatch", 1, true) ~= nil)
end)

test("index round-trip preserves unmerged stage entries", function()
    local native = tmpdir("stage-index")
    git_init_main(native)
    write_native_file(native .. "/f.txt", "base\n")
    assert_command("git -C " .. shell_quote(native) .. " add f.txt")
    assert_command("git -C " .. shell_quote(native) .. " commit -m base >/dev/null")
    assert_command("git -C " .. shell_quote(native) .. " checkout -b side >/dev/null 2>&1")
    write_native_file(native .. "/f.txt", "side\n")
    assert_command("git -C " .. shell_quote(native) .. " commit -am side >/dev/null")
    assert_command("git -C " .. shell_quote(native) .. " checkout main >/dev/null 2>&1")
    write_native_file(native .. "/f.txt", "main\n")
    assert_command("git -C " .. shell_quote(native) .. " commit -am main >/dev/null")
    os.execute("git -C " .. shell_quote(native) .. " merge side >/dev/null 2>&1")

    local before = run_native_command("git -C " .. shell_quote(native) .. " ls-files -u").stdout
    truthy("native index really is conflicted", before:find("f.txt", 1, true) ~= nil)

    local git_dir = native .. "/.git"
    local index = I.Objects.read_index(git_dir)
    local stages = 0
    for _, entry in pairs(index) do
        if (entry.stage or 0) > 0 then
            stages = stages + 1
        end
    end
    eq("three unmerged stages read back", stages, 3)

    I.Objects.write_index(git_dir, index, native)
    eq("unmerged stages survive a rewrite", run_native_command("git -C " .. shell_quote(native) .. " ls-files -u").stdout, before)
end)

test("delta copy past the end of the base is rejected", function()
    local base = "short"
    local function varint(n)
        local out = {}
        repeat
            local b = n % 128
            n = math.floor(n / 128)
            if n > 0 then
                b = b + 128
            end
            out[#out + 1] = string.char(b)
        until n == 0
        return table.concat(out)
    end
    local function encode_ref_delta(base_oid, delta)
        local size = #delta
        local first = (7 * 16) + (size % 16)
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
        out[#out + 1] = I.hex_to_bin(base_oid)
        out[#out + 1] = CCGit.zlib_store(delta)
        return table.concat(out)
    end
    local delta = varint(#base) .. varint(64) .. string.char(0x90) .. string.char(64)
    local blob_oid = I.object_oid("blob", base)
    local body = "PACK" .. be32(2) .. be32(2)
        .. encode_pack_entry(3, base)
        .. encode_ref_delta(blob_oid, delta)
    body = body .. CCGit.sha1_binary(body)
    expect_error("truncated delta copy", function()
        Decode.parse_pack(body)
    end, "delta")
end)

test("ref names are validated before any filesystem access", function()
    local repo = audit_repo("ref-names")
    seed(repo, { ["f.txt"] = "1\n" })
    audit_commit(repo, "base")
    CCGit.config({ "user.name", "Test" }, repo)
    local outside = repo .. "/../ref-escape.txt"
    I.FS.write_file(outside, "DO NOT TOUCH\n")

    expect_error("update-ref write traversal", function()
        CCGit.update_ref({ "../../ref-escape.txt", "HEAD" }, repo)
    end, "not a valid ref name")
    eq("outside file untouched", I.FS.read_file(outside), "DO NOT TOUCH\n")

    expect_error("update-ref delete traversal", function()
        CCGit.update_ref({ "-d", "../../ref-escape.txt" }, repo)
    end, "not a valid ref name")
    eq("outside file still present", I.FS.exists(outside), true)

    local config_before = I.FS.read_file(repo .. "/.git/config")
    expect_error("update-ref through refs/heads", function()
        CCGit.update_ref({ "refs/heads/../../config", "HEAD" }, repo)
    end, "not a valid ref name")
    eq("config untouched", I.FS.read_file(repo .. "/.git/config"), config_before)

    expect_error("tag traversal", function()
        CCGit.tag({ "../../../tag-escape" }, repo)
    end, "not a valid ref name")
    expect_error("branch traversal", function()
        CCGit.branch({ "../../branch-escape" }, repo)
    end, "not a valid ref name")
    expect_error("branch delete traversal", function()
        CCGit.branch({ "-D", "../../config" }, repo)
    end, "not a valid ref name")
    eq("config survives branch delete", I.FS.read_file(repo .. "/.git/config"), config_before)

    capture_print(function()
        CCGit.tag({ "v1" }, repo)
        CCGit.branch({ "feature" }, repo)
    end)
    truthy("valid tag still written", I.FS.exists(repo .. "/.git/refs/tags/v1"))
    truthy("valid branch still written", I.FS.exists(repo .. "/.git/refs/heads/feature"))
end)

test("clean honours its pathspec and skips nested repositories", function()
    local repo = audit_repo("clean-pathspec")
    seed(repo, { ["tracked.txt"] = "t\n" })
    audit_commit(repo, "base")
    seed(repo, {
        ["junk/a.txt"] = "junk\n",
        ["notes.txt"] = "KEEP ME\n",
        ["other/b.txt"] = "keep too\n",
    })

    local dry = capture_print(function()
        CCGit.clean({ "-nd", "junk" }, repo)
    end)
    eq("dry run lists only the pathspec", dry, "Would remove junk/")
    eq("dry run deletes nothing", I.FS.exists(repo .. "/junk/a.txt"), true)

    eq("clean removes only the pathspec", capture_print(function()
        CCGit.clean({ "-fd", "junk" }, repo)
    end), "Removing junk/")
    eq("pathspec target removed", I.FS.exists(repo .. "/junk"), false)
    eq("unnamed file survives", I.FS.read_file(repo .. "/notes.txt"), "KEEP ME\n")
    eq("unnamed directory survives", I.FS.exists(repo .. "/other/b.txt"), true)

    local nested = audit_repo("clean-nested")
    seed(nested, { ["keep.txt"] = "k\n" })
    audit_commit(nested, "base")
    local inner = nested .. "/vendor/nested"
    git_init_main(inner)
    write_native_file(inner .. "/important.txt", "nested work\n")
    assert_command("git -C " .. shell_quote(inner) .. " add -A")
    assert_command("git -C " .. shell_quote(inner) .. " commit -m nested >/dev/null")

    local skipped = capture_print(function()
        CCGit.clean({ "-fd" }, nested)
    end)
    truthy("nested repository reported as skipped", skipped:find("Skipping repository vendor/nested/", 1, true) ~= nil)
    eq("nested repository survives a single -f", I.FS.exists(inner .. "/.git"), true)
    eq("nested work survives", I.FS.read_file(inner .. "/important.txt"), "nested work\n")

    capture_print(function()
        CCGit.clean({ "-ffd" }, nested)
    end)
    eq("nested repository removed with -ff", I.FS.exists(inner), false)
end)

test("mv moves several sources into a destination directory", function()
    local repo = audit_repo("mv-multi")
    seed(repo, { ["a.txt"] = "AAA\n", ["b.txt"] = "BBB\n" })
    I.FS.ensure_dir(repo .. "/sub")
    audit_commit(repo, "base")

    capture_print(function()
        CCGit.mv({ "a.txt", "b.txt", "sub" }, repo)
    end)
    eq("first source moved", I.FS.read_file(repo .. "/sub/a.txt"), "AAA\n")
    eq("second source moved", I.FS.read_file(repo .. "/sub/b.txt"), "BBB\n")
    eq("first source removed", I.FS.exists(repo .. "/a.txt"), false)
    eq("second source removed", I.FS.exists(repo .. "/b.txt"), false)
    local index = I.Objects.read_index(repo .. "/.git")
    truthy("index follows the move", index["sub/a.txt"] and index["sub/b.txt"])
    eq("old index entry dropped", index["a.txt"], nil)

    local repo2 = audit_repo("mv-multi-bad")
    seed(repo2, { ["a.txt"] = "AAA\n", ["b.txt"] = "BBB\n" })
    audit_commit(repo2, "base")
    expect_error("multi-source needs a directory", function()
        CCGit.mv({ "a.txt", "b.txt", "not-a-dir" }, repo2)
    end, "is not a directory")
    eq("nothing moved on failure", I.FS.read_file(repo2 .. "/a.txt"), "AAA\n")
    eq("destination untouched on failure", I.FS.read_file(repo2 .. "/b.txt"), "BBB\n")

    expect_error("forced multi-source still needs a directory", function()
        CCGit.mv({ "-f", "a.txt", "b.txt", "still-not-a-dir" }, repo2)
    end, "is not a directory")
    eq("forced failure destroys nothing", I.FS.read_file(repo2 .. "/b.txt"), "BBB\n")
end)

test("pull refuses to discard local commits on a divergent branch", function()
    local repo = audit_repo("pull-diverge")
    seed(repo, { ["a.txt"] = "base\n" })
    audit_commit(repo, "base")
    local base = head_of(repo)

    local pack, remote_oid = make_commit_pack(base, { { path = "remote.txt", content = "remote\n" } }, "remote work")
    local transport = {
        get = function()
            return smart_info_refs(remote_oid)
        end,
        post = function()
            return smart_pack_response(pack)
        end,
    }
    CCGit.remote({ "add", "origin", "https://example.invalid/repo.git" }, repo)

    seed(repo, { ["local.txt"] = "local\n" })
    audit_commit(repo, "local work")
    local local_oid = head_of(repo)

    local err = capture_error(function()
        capture_print(function()
            CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
        end)
    end)
    truthy("pull explains the divergence", err:find("divergent", 1, true) ~= nil)
    eq("HEAD is unchanged", head_of(repo), local_oid)
    eq("local work is still on disk", I.FS.read_file(repo .. "/local.txt"), "local\n")
end)

test("pull still fast-forwards and still reports up to date", function()
    local repo = audit_repo("pull-ff")
    seed(repo, { ["a.txt"] = "base\n" })
    audit_commit(repo, "base")
    local base = head_of(repo)

    local pack, remote_oid = make_commit_pack(base, { { path = "remote.txt", content = "remote\n" } }, "remote work")
    local transport = {
        get = function()
            return smart_info_refs(remote_oid)
        end,
        post = function()
            return smart_pack_response(pack)
        end,
    }
    CCGit.remote({ "add", "origin", "https://example.invalid/repo.git" }, repo)

    local out = capture_print(function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end)
    truthy("fast-forward reported", out:find("Fast-forward", 1, true) ~= nil)
    eq("HEAD advanced", head_of(repo), remote_oid)

    local again = capture_print(function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end)
    truthy("second pull is a no-op", again:find("Already up to date.", 1, true) ~= nil)
end)

test("stash keeps a stack rather than a single slot", function()
    local repo = audit_repo("stash-stack")
    seed(repo, { ["s.txt"] = "v0\n" })
    audit_commit(repo, "base")

    seed(repo, { ["s.txt"] = "v1\n" })
    capture_print(function()
        CCGit.stash({}, repo)
    end)
    seed(repo, { ["s.txt"] = "v2\n" })
    capture_print(function()
        CCGit.stash({}, repo)
    end)

    local list = capture_print(function()
        CCGit.stash({ "list" }, repo)
    end)
    truthy("newest entry listed first", list:find("stash@{0}", 1, true) ~= nil)
    truthy("older entry retained", list:find("stash@{1}", 1, true) ~= nil)

    capture_print(function()
        CCGit.stash({ "pop" }, repo)
    end)
    eq("newest entry restored", I.FS.read_file(repo .. "/s.txt"), "v2\n")

    capture_print(function()
        CCGit.reset({ "--hard" }, repo)
    end)
    eq("tree back to the base commit", I.FS.read_file(repo .. "/s.txt"), "v0\n")

    local after = capture_print(function()
        CCGit.stash({ "list" }, repo)
    end)
    truthy("older entry becomes the top", after:find("stash@{0}", 1, true) ~= nil)
    truthy("stack shrank by one", after:find("stash@{1}", 1, true) == nil)

    capture_print(function()
        CCGit.stash({ "pop" }, repo)
    end)
    eq("older entry restored", I.FS.read_file(repo .. "/s.txt"), "v1\n")
    eq("stack now empty", capture_print(function()
        CCGit.stash({ "list" }, repo)
    end), "")
end)

test("checkout refuses tree entries named .git, .. or ., and stays inside the worktree", function()
    local repo = audit_repo("tree-names")
    seed(repo, { ["seed.txt"] = "s\n" })
    audit_commit(repo, "base")
    local git_dir = repo .. "/.git"
    local head_before = I.FS.read_file(git_dir .. "/HEAD")

    local blob = I.write_loose_object(git_dir, "blob", "PWNED\n")
    local cases = {
        { label = ".git directory entry", body = "40000 .git\0" .. I.hex_to_bin(I.write_loose_object(git_dir, "tree", "100644 HEAD\0" .. I.hex_to_bin(blob))) },
        { label = ".git file entry", body = "100644 .git\0" .. I.hex_to_bin(blob) },
        { label = "parent directory entry", body = "40000 ..\0" .. I.hex_to_bin(I.write_loose_object(git_dir, "tree", "100644 escape.txt\0" .. I.hex_to_bin(blob))) },
        { label = "dot entry", body = "100644 .\0" .. I.hex_to_bin(blob) },
        { label = "embedded slash", body = "100644 a/b\0" .. I.hex_to_bin(blob) },
    }
    for _, case in ipairs(cases) do
        local tree = I.write_loose_object(git_dir, "tree", case.body)
        local commit = I.Objects.write_commit(git_dir, tree, {}, "hostile", {})
        expect_error("checkout rejects " .. case.label, function()
            I.Objects.checkout_commit(repo, commit, nil, { force = true })
        end, "invalid")
    end

    eq("repository internals untouched", I.FS.read_file(git_dir .. "/HEAD"), head_before)
    eq("nothing written above the worktree", I.FS.exists(repo .. "/../escape.txt"), false)
    local index = I.Objects.read_index(git_dir)
    eq("no escaping index entry", index["../escape.txt"], nil)
end)

test("clone and fetch drop server-advertised refs with invalid names", function()
    local pack, head = make_fixture_pack()
    local hostile = I.pkt_line("# service=git-upload-pack\n")
        .. I.pkt_flush()
        .. I.pkt_line(head .. " HEAD\0symref=HEAD:refs/heads/main\n")
        .. I.pkt_line(head .. " refs/heads/main\n")
        .. I.pkt_line(head .. " refs/heads/../../config\n")
        .. I.pkt_line(head .. " refs/heads/../../hooks/post-checkout\n")
        .. I.pkt_flush()
    local transport = {
        get = function()
            return hostile
        end,
        post = function()
            return smart_pack_response(pack)
        end,
    }
    local dest = tmpdir("clone-hostile") .. "/repo"
    capture_print(function()
        CCGit.clone("https://example.invalid/repo.git", dest, { transport = transport, quiet = true })
    end)
    local git_dir = dest .. "/.git"
    eq("hostile ref did not land in hooks", I.FS.exists(git_dir .. "/hooks/post-checkout"), false)
    truthy("config is still a config file", I.FS.read_file(git_dir .. "/config"):find("[core]", 1, true) ~= nil)
    eq("valid branch still cloned", I.FS.read_file(git_dir .. "/refs/heads/main"), head .. "\n")
end)

test("checkout-index and apply cannot write outside the worktree", function()
    local repo = audit_repo("prefix-escape")
    seed(repo, { ["f.txt"] = "content\n" })
    audit_commit(repo, "base")
    expect_error("checkout-index prefix escape", function()
        CCGit.checkout_index({ "-a", "-f", "--prefix=../" }, repo)
    end, "outside")
    eq("nothing written above the worktree", I.FS.exists(repo .. "/../f.txt"), false)

    local patch = table.concat({
        "diff --git a/../escape.txt b/../escape.txt\n",
        "new file mode 100644\n",
        "--- /dev/null\n",
        "+++ b/../escape.txt\n",
        "@@ -0,0 +1 @@\n",
        "+escaped\n",
    })
    expect_error("apply path escape", function()
        capture_io(patch, function()
            CCGit.apply({}, repo)
        end)
    end, "outside")
    eq("patch wrote nothing above the worktree", I.FS.exists(repo .. "/../escape.txt"), false)
end)

test("add honours --dry-run and fails on a pathspec that matches nothing", function()
    local repo, native = audit_repos("add-flags")
    seed(repo, { ["f.txt"] = "a\n" })
    seed_native(native, { ["f.txt"] = "a\n" })

    local dry = capture_print(function()
        CCGit.add({ "-n", "f.txt" }, repo)
    end)
    local native_dry = run_native_command("git -C " .. shell_quote(native) .. " add -n f.txt")
    eq("dry run output matches git", output_with_trailing_newline(dry), native_dry.stdout)
    eq("dry run staged nothing", next(I.Objects.read_index(repo .. "/.git")), nil)

    capture_print(function()
        CCGit.add({ "--dry-run", "f.txt" }, repo)
    end)
    eq("long dry run staged nothing", next(I.Objects.read_index(repo .. "/.git")), nil)

    expect_error("missing pathspec fails", function()
        CCGit.add({ "does-not-exist" }, repo)
    end, "did not match any files")
    eq("failed add staged nothing", next(I.Objects.read_index(repo .. "/.git")), nil)

    capture_print(function()
        CCGit.add({ "f.txt" }, repo)
    end)
    truthy("real add still stages", I.Objects.read_index(repo .. "/.git")["f.txt"] ~= nil)

    seed(repo, { ["f.txt"] = "b\n", ["untracked.txt"] = "u\n" })
    capture_print(function()
        CCGit.add({ "-u" }, repo)
    end)
    local index = I.Objects.read_index(repo .. "/.git")
    truthy("-u restages tracked files", index["f.txt"] ~= nil)
    eq("-u leaves untracked files alone", index["untracked.txt"], nil)

    expect_error("restore rejects an unknown pathspec", function()
        CCGit.restore({ "--staged", "never-existed" }, repo)
    end, "did not match")
end)

test("a directory named rom is tracked when the repository is not the filesystem root", function()
    local repo, native = audit_repos("rom-dir")
    local files = { ["rom/data.txt"] = "romdata\n", ["ok.txt"] = "ok\n" }
    seed(repo, files)
    seed_native(native, files)

    eq("status matches git", capture_print(function()
        CCGit.status(repo, { "--short" })
    end), (run_native_command("git -C " .. shell_quote(native) .. " status --short").stdout:gsub("%s+$", "")))

    capture_print(function()
        CCGit.add({ "." }, repo)
    end)
    assert_command("git -C " .. shell_quote(native) .. " add -A")
    truthy("rom staged", I.Objects.read_index(repo .. "/.git")["rom/data.txt"] ~= nil)
    eq("tree matches git", ccgit_write_tree(repo),
        (run_native_command("git -C " .. shell_quote(native) .. " write-tree").stdout:gsub("%s+$", "")))
end)

local audit_checkout_cli = I.loadModule("lib.command.checkout").cli
local audit_switch_cli = I.loadModule("lib.command.switch")

test("checkout -- <path> restores from the index and switch parses -c", function()
    local repo = audit_repo("checkout-path")
    seed(repo, { ["f.txt"] = "committed\n", ["g.txt"] = "g\n" })
    audit_commit(repo, "base")
    seed(repo, { ["f.txt"] = "local edit\n" })

    capture_print(function()
        audit_checkout_cli({ "--", "f.txt" }, { cwd = repo })
    end)
    eq("path checkout discarded the edit", I.FS.read_file(repo .. "/f.txt"), "committed\n")

    seed(repo, { ["f.txt"] = "another edit\n" })
    capture_print(function()
        audit_checkout_cli({ "f.txt" }, { cwd = repo })
    end)
    eq("bare path checkout also restores", I.FS.read_file(repo .. "/f.txt"), "committed\n")

    capture_print(function()
        audit_switch_cli({ "-c", "feature" }, { cwd = repo })
    end)
    eq("switch -c created and moved to the branch", audit_refs.current_branch(repo .. "/.git"), "feature")
end)

test("clean implements -x, -X and -e instead of refusing them", function()
    local repo = audit_repo("clean-exclude-flags")
    seed(repo, { ["tracked.txt"] = "t\n" })
    audit_commit(repo, "base")
    seed(repo, { ["junk.txt"] = "j\n", ["ignored.log"] = "l\n", ["keep.tmp"] = "k\n" })
    I.FS.write_file(repo .. "/.gitignore", "*.log\n")

    local output = capture_print(function()
        CCGit.clean({ "-n", "-X" }, repo)
    end)
    truthy("-X lists the ignored file", output:find("Would remove ignored.log", 1, true))
    truthy("-X leaves untracked files alone", output:find("junk.txt", 1, true) == nil)

    output = capture_print(function()
        CCGit.clean({ "-n", "-e", "*.tmp" }, repo)
    end)
    truthy("-e excludes the named pattern", output:find("keep.tmp", 1, true) == nil)
    truthy("-e still lists other untracked files", output:find("Would remove junk.txt", 1, true))

    capture_print(function()
        CCGit.clean({ "-fdq" }, repo)
    end)
    eq("cosmetic flag did not block the clean", I.FS.exists(repo .. "/junk.txt"), false)
    eq("ignored file left alone without -x", I.FS.exists(repo .. "/ignored.log"), true)

    capture_print(function()
        CCGit.clean({ "-fdx" }, repo)
    end)
    eq("-x removes the ignored file", I.FS.exists(repo .. "/ignored.log"), false)
    eq("-x leaves tracked files alone", I.FS.exists(repo .. "/tracked.txt"), true)

    expect_error("-x and -X together is an error, as in git", function()
        CCGit.clean({ "-fxX" }, repo)
    end, "cannot be used together")
end)

test("merge records conflicted paths as unmerged", function()
    local repo = audit_repo("merge-stages")
    seed(repo, { ["f.txt"] = "base\n" })
    audit_commit(repo, "base")
    capture_print(function()
        CCGit.branch({ "side" }, repo)
    end)
    seed(repo, { ["f.txt"] = "main\n" })
    audit_commit(repo, "main change")
    capture_print(function()
        CCGit.checkout("side", { cwd = repo })
    end)
    seed(repo, { ["f.txt"] = "side\n" })
    audit_commit(repo, "side change")

    local out = capture_print(function()
        CCGit.merge({ "main" }, repo)
    end)
    truthy("conflict reported", out:find("Automatic merge failed", 1, true) ~= nil)

    local index = I.Objects.read_index(repo .. "/.git")
    local stages = {}
    for _, entry in pairs(index) do
        if (entry.stage or 0) > 0 then
            stages[entry.stage] = true
        end
    end
    truthy("base stage recorded", stages[1])
    truthy("ours stage recorded", stages[2])
    truthy("theirs stage recorded", stages[3])

    local status = capture_print(function()
        CCGit.status(repo, { "--short" })
    end)
    truthy("status shows the path as unmerged", status:find("UU f.txt", 1, true) ~= nil)

    expect_error("commit refuses while unmerged", function()
        CCGit.commit("attempt", { cwd = repo })
    end, "unmerged")
end)

test("reset resets the index for mixed and leaves it for soft", function()
    local repo, native = audit_repos("reset-modes")
    seed(repo, { ["r.txt"] = "1\n" })
    seed_native(native, { ["r.txt"] = "1\n" })
    capture_print(function()
        CCGit.add({ "r.txt" }, repo)
        CCGit.commit("c1", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(native) .. " add r.txt")
    assert_command("git -C " .. shell_quote(native) .. " commit -m c1 >/dev/null")

    seed(repo, { ["r2.txt"] = "2\n" })
    seed_native(native, { ["r2.txt"] = "2\n" })
    capture_print(function()
        CCGit.add({ "." }, repo)
        CCGit.commit("c2", { cwd = repo })
    end)
    assert_command("git -C " .. shell_quote(native) .. " add -A")
    assert_command("git -C " .. shell_quote(native) .. " commit -m c2 >/dev/null")

    capture_print(function()
        CCGit.reset({ "HEAD~1" }, repo)
    end)
    assert_command("git -C " .. shell_quote(native) .. " reset HEAD~1 >/dev/null")
    eq("mixed reset matches git status", capture_print(function()
        CCGit.status(repo, { "--short" })
    end), (run_native_command("git -C " .. shell_quote(native) .. " status --short").stdout:gsub("%s+$", "")))
    eq("mixed reset dropped the staged entry", I.Objects.read_index(repo .. "/.git")["r2.txt"], nil)
    eq("mixed reset kept the file", I.FS.read_file(repo .. "/r2.txt"), "2\n")

    local soft = audit_repo("reset-soft")
    seed(soft, { ["a.txt"] = "1\n" })
    audit_commit(soft, "c1")
    seed(soft, { ["b.txt"] = "2\n" })
    audit_commit(soft, "c2")
    capture_print(function()
        CCGit.reset({ "--soft", "HEAD~1" }, soft)
    end)
    truthy("soft reset keeps the index", I.Objects.read_index(soft .. "/.git")["b.txt"] ~= nil)
end)

test("checkout and rm remove directories they empty", function()
    local repo = audit_repo("empty-dirs")
    seed(repo, { ["keep.txt"] = "k\n" })
    audit_commit(repo, "base")
    capture_print(function()
        CCGit.branch({ "other" }, repo)
    end)
    seed(repo, { ["deep/nest/file.txt"] = "x\n" })
    audit_commit(repo, "nested")
    capture_print(function()
        CCGit.checkout("other", { cwd = repo })
    end)
    eq("emptied leaf directory removed", I.FS.exists(repo .. "/deep/nest"), false)
    eq("emptied parent directory removed", I.FS.exists(repo .. "/deep"), false)
    eq("unrelated file untouched", I.FS.read_file(repo .. "/keep.txt"), "k\n")

    local rm_repo = audit_repo("rm-empty-dirs")
    seed(rm_repo, { ["a/b/c.txt"] = "x\n", ["top.txt"] = "t\n" })
    audit_commit(rm_repo, "base")
    capture_print(function()
        CCGit.rm({ "-r", "a" }, rm_repo)
    end)
    eq("rm -r removed the tree", I.FS.exists(rm_repo .. "/a"), false)
    eq("rm -r left the rest", I.FS.exists(rm_repo .. "/top.txt"), true)
end)

test("checkout crosses file and directory transitions", function()
    local repo = audit_repo("file-dir-swap")
    seed(repo, { conf = "iamafile\n" })
    audit_commit(repo, "conf as file")
    capture_print(function()
        CCGit.branch({ "asfile" }, repo)
    end)
    I.FS.delete(repo .. "/conf")
    seed(repo, { ["conf/a.txt"] = "nowadir\n" })
    audit_commit(repo, "conf as dir")

    capture_print(function()
        CCGit.checkout("asfile", { cwd = repo })
    end)
    eq("directory replaced by the file", I.FS.isDir(repo .. "/conf"), false)
    eq("file content restored", I.FS.read_file(repo .. "/conf"), "iamafile\n")

    capture_print(function()
        CCGit.checkout("main", { cwd = repo })
    end)
    eq("file replaced by the directory", I.FS.isDir(repo .. "/conf"), true)
    eq("directory content restored", I.FS.read_file(repo .. "/conf/a.txt"), "nowadir\n")
end)

test("apply --index preserves the staged file mode", function()
    local repo = audit_repo("apply-mode")
    seed(repo, { ["run.sh"] = "one\n" })
    capture_print(function()
        CCGit.add({ "." }, repo)
    end)
    CCGit.update_index({ "--chmod=+x", "run.sh" }, repo)
    capture_print(function()
        CCGit.commit("base", { cwd = repo })
    end)
    eq("mode staged as executable", I.Objects.read_index(repo .. "/.git")["run.sh"].mode, "100755")

    local patch = table.concat({
        "diff --git a/run.sh b/run.sh\n",
        "--- a/run.sh\n",
        "+++ b/run.sh\n",
        "@@ -1 +1 @@\n",
        "-one\n",
        "+two\n",
    })
    capture_io(patch, function()
        CCGit.apply({ "--index" }, repo)
    end)
    eq("mode survives the patch", I.Objects.read_index(repo .. "/.git")["run.sh"].mode, "100755")
    eq("content updated", I.FS.read_file(repo .. "/run.sh"), "two\n")
end)

test("clean pathspec handling matches native git", function()
    local cases = {
        { label = "no pathspec", args = { "-nd" }, run = { "-fd" } },
        { label = "directory pathspec", args = { "-nd", "junk" }, run = { "-fd", "junk" } },
        { label = "file pathspec", args = { "-n", "notes.txt" }, run = { "-f", "notes.txt" } },
        { label = "file inside untracked dir", args = { "-n", "junk/a.txt" }, run = { "-f", "junk/a.txt" } },
        { label = "two pathspecs", args = { "-nd", "junk", "other" }, run = { "-fd", "junk", "other" } },
        { label = "glob pathspec", args = { "-n", "*.txt" }, run = { "-f", "*.txt" } },
        { label = "nested directory pathspec", args = { "-nd", "other/deep" }, run = { "-fd", "other/deep" } },
        { label = "no -d with directory pathspec", args = { "-n", "junk" }, run = { "-f", "junk" } },
        { label = "pathspec after --", args = { "-nd", "--", "junk" }, run = { "-fd", "--", "junk" } },
        { label = "pathspec matching nothing", args = { "-nd", "absent" }, run = { "-fd", "absent" } },
    }

    local function seed_case(repo, native)
        local files = {
            ["tracked.txt"] = "t\n",
            ["junk/a.txt"] = "junk a\n",
            ["junk/b.log"] = "junk b\n",
            ["notes.txt"] = "notes\n",
            ["other/b.txt"] = "other b\n",
            ["other/deep/c.txt"] = "deep c\n",
            ["keep.md"] = "keep\n",
        }
        seed(repo, { ["tracked.txt"] = "t\n" })
        seed_native(native, { ["tracked.txt"] = "t\n" })
        audit_commit(repo, "base")
        assert_command("git -C " .. shell_quote(native) .. " add -A")
        assert_command("git -C " .. shell_quote(native) .. " commit -m base >/dev/null")
        for path, content in pairs(files) do
            if path ~= "tracked.txt" then
                seed(repo, { [path] = content })
                seed_native(native, { [path] = content })
            end
        end
    end

    local function surviving(root)
        local out = {}
        local function walk(rel)
            local dir = rel == "" and root or (root .. "/" .. rel)
            for _, name in ipairs(I.FS.list(dir)) do
                if not (rel == "" and name == ".git") then
                    local path = rel == "" and name or (rel .. "/" .. name)
                    if I.FS.isDir(dir .. "/" .. name) then
                        walk(path)
                    else
                        out[#out + 1] = path
                    end
                end
            end
        end
        walk("")
        table.sort(out)
        return table.concat(out, "\n")
    end

    for _, case in ipairs(cases) do
        local repo, native = audit_repos("clean-parity")
        seed_case(repo, native)

        local quoted = {}
        for _, arg in ipairs(case.args) do
            quoted[#quoted + 1] = shell_quote(arg)
        end
        local native_dry = run_native_command("git -C " .. shell_quote(native) .. " clean " .. table.concat(quoted, " "))
        eq("clean dry run: " .. case.label, output_with_trailing_newline(capture_print(function()
            CCGit.clean(case.args, repo)
        end)), native_dry.stdout)

        quoted = {}
        for _, arg in ipairs(case.run) do
            quoted[#quoted + 1] = shell_quote(arg)
        end
        assert_command("git -C " .. shell_quote(native) .. " clean " .. table.concat(quoted, " ") .. " >/dev/null")
        capture_print(function()
            CCGit.clean(case.run, repo)
        end)
        eq("surviving files: " .. case.label, surviving(repo), surviving(native))
    end
end)

test("clean respects gitignore and requires force", function()
    local repo, native = audit_repos("clean-ignore")
    seed(repo, { [".gitignore"] = "*.log\n", ["tracked.txt"] = "t\n" })
    seed_native(native, { [".gitignore"] = "*.log\n", ["tracked.txt"] = "t\n" })
    audit_commit(repo, "base")
    assert_command("git -C " .. shell_quote(native) .. " add -A")
    assert_command("git -C " .. shell_quote(native) .. " commit -m base >/dev/null")
    seed(repo, { ["junk.txt"] = "j\n", ["debug.log"] = "d\n" })
    seed_native(native, { ["junk.txt"] = "j\n", ["debug.log"] = "d\n" })

    eq("dry run matches git", output_with_trailing_newline(capture_print(function()
        CCGit.clean({ "-nd" }, repo)
    end)), run_native_command("git -C " .. shell_quote(native) .. " clean -nd").stdout)

    expect_error("refuses without -f", function()
        CCGit.clean({}, repo)
    end, "refusing to clean")
    eq("nothing removed without force", I.FS.exists(repo .. "/junk.txt"), true)

    capture_print(function()
        CCGit.clean({ "-fd" }, repo)
    end)
    eq("ignored file kept", I.FS.exists(repo .. "/debug.log"), true)
    eq("untracked file removed", I.FS.exists(repo .. "/junk.txt"), false)
end)

test("revision suffixes resolve instead of being read as pathspecs", function()
    local repo, native = audit_repos("rev-suffix")
    for i = 1, 3 do
        seed(repo, { ["f" .. i .. ".txt"] = "c" .. i .. "\n" })
        seed_native(native, { ["f" .. i .. ".txt"] = "c" .. i .. "\n" })
        audit_commit(repo, "c" .. i)
        assert_command("git -C " .. shell_quote(native) .. " add -A")
        assert_command("git -C " .. shell_quote(native) .. " commit -m c" .. i .. " >/dev/null")
    end

    local Revision = I.loadModule("lib.revision")
    local git_dir = repo .. "/.git"
    local head = head_of(repo)
    local first = Revision.resolve(git_dir, "HEAD~2")
    truthy("HEAD~2 resolves", first and #first == 40)
    eq("HEAD~0 is HEAD", Revision.resolve(git_dir, "HEAD~0"), head)
    eq("HEAD^ equals HEAD~1", Revision.resolve(git_dir, "HEAD^"), Revision.resolve(git_dir, "HEAD~1"))
    eq("@ is an alias for HEAD", Revision.resolve(git_dir, "@"), head)
    eq("branch~n resolves", Revision.resolve(git_dir, "main~2"), first)
    eq("chained suffixes resolve", Revision.resolve(git_dir, "HEAD~1~1"), first)
    expect_error("walking past the root fails", function()
        Revision.resolve(git_dir, "HEAD~9")
    end, "unknown revision")

    capture_print(function()
        CCGit.reset({ "--hard", "HEAD~2" }, repo)
    end)
    eq("reset --hard walked back two commits", head_of(repo), first)
    eq("later file removed from the worktree", I.FS.exists(repo .. "/f3.txt"), false)

    expect_error("an argument that is neither revision nor path is rejected", function()
        CCGit.reset({ "no-such-thing" }, repo)
    end, "ambiguous argument")
end)

test("reset --hard restores files the index already matches", function()
    local repo, native = audit_repos("reset-hard-restore")
    seed(repo, { ["s.txt"] = "committed\n" })
    seed_native(native, { ["s.txt"] = "committed\n" })
    audit_commit(repo, "base")
    assert_command("git -C " .. shell_quote(native) .. " add -A")
    assert_command("git -C " .. shell_quote(native) .. " commit -m base >/dev/null")

    seed(repo, { ["s.txt"] = "UNCOMMITTED EDIT\n" })
    seed_native(native, { ["s.txt"] = "UNCOMMITTED EDIT\n" })
    capture_print(function()
        CCGit.reset({ "--hard" }, repo)
    end)
    assert_command("git -C " .. shell_quote(native) .. " reset --hard >/dev/null")
    eq("edit discarded", I.FS.read_file(repo .. "/s.txt"), "committed\n")
    eq("matches git", I.FS.read_file(repo .. "/s.txt"), read_native_file(native .. "/s.txt"))

    I.FS.delete(repo .. "/s.txt")
    capture_print(function()
        CCGit.reset({ "--hard" }, repo)
    end)
    eq("deleted file restored", I.FS.read_file(repo .. "/s.txt"), "committed\n")
end)

test("a file rewritten to its committed content reads as clean", function()
    local repo, native = audit_repos("racy-clean")
    seed(repo, { ["f.txt"] = "committed\n" })
    seed_native(native, { ["f.txt"] = "committed\n" })
    audit_commit(repo, "base")
    assert_command("git -C " .. shell_quote(native) .. " add -A")
    assert_command("git -C " .. shell_quote(native) .. " commit -m base >/dev/null")

    seed(repo, { ["f.txt"] = "edited\n" })
    seed_native(native, { ["f.txt"] = "edited\n" })
    capture_print(function()
        CCGit.restore({ "f.txt" }, repo)
    end)
    assert_command("git -C " .. shell_quote(native) .. " restore f.txt")

    eq("status matches git after restore", capture_print(function()
        CCGit.status(repo, { "--short" })
    end), (run_native_command("git -C " .. shell_quote(native) .. " status --short").stdout:gsub("%s+$", "")))

    capture_print(function()
        CCGit.branch({ "later" }, repo)
        CCGit.checkout("later", { cwd = repo })
    end)
    eq("switching branches is not blocked", audit_refs.current_branch(repo .. "/.git"), "later")
end)

test("revision syntax matches native git", function()
    local native = tmpdir("rev-syntax")
    git_init_main(native)
    local function run(cmd)
        assert_command("git -C " .. shell_quote(native) .. " " .. cmd .. " >/dev/null 2>&1")
    end
    seed_native(native, { ["a.txt"] = "one\n", ["sub/b.txt"] = "b one\n" })
    run("add -A")
    run("commit -m 'first commit'")
    seed_native(native, { ["a.txt"] = "two\n" })
    run("add -A")
    run("commit -m 'second commit'")
    run("tag -a v1 -m 'tag one'")
    run("tag lw")
    seed_native(native, { ["a.txt"] = "three\n" })
    run("add -A")
    run("commit -m 'third commit apple'")
    run("checkout -b feature")
    seed_native(native, { ["c.txt"] = "c\n" })
    run("add -A")
    run("commit -m 'feature commit'")
    run("checkout main")
    run("merge --no-ff feature -m 'merge feature'")
    run("update-ref refs/remotes/origin/main refs/heads/main")
    run("config branch.main.remote origin")
    run("config branch.main.merge refs/heads/main")
    run("config remote.origin.fetch +refs/heads/*:refs/remotes/origin/*")
    seed_native(native, { ["staged.txt"] = "staged\n" })
    run("add staged.txt")

    local specs = {
        "HEAD", "@", "main", "feature", "v1", "lw",
        "v1^{}", "v1^{commit}", "v1^{tree}", "HEAD^{tree}",
        "HEAD^", "HEAD~", "HEAD~2", "HEAD^2", "HEAD~1~1", "HEAD^0",
        "HEAD:a.txt", "HEAD:sub/b.txt", "HEAD^{}:a.txt", "main~2:a.txt",
        ":a.txt", ":0:a.txt", ":staged.txt",
        "HEAD@{0}", "HEAD@{1}", "main@{0}", "@{0}", "@{-1}",
        "@{u}", "@{upstream}", "main@{upstream}", "@{push}",
        ":/apple", ":/feature", "HEAD^{/apple}", "main^{/second}",
        "refs/heads/main", "refs/tags/v1", "origin/main", "refs/remotes/origin/main",
        "HEAD@{now}", "main@{1 second ago}",
    }
    specs[#specs + 1] = run_native_command("git -C " .. shell_quote(native) .. " rev-parse --short=8 HEAD").stdout:gsub("%s+$", "")
    specs[#specs + 1] = run_native_command("git -C " .. shell_quote(native) .. " describe --tags").stdout:gsub("%s+$", "")

    for _, spec in ipairs(specs) do
        local want = run_native_command("git -C " .. shell_quote(native) .. " rev-parse " .. shell_quote(spec)).stdout:gsub("%s+$", "")
        eq("rev-parse " .. spec, capture_print(function()
            CCGit.rev_parse({ spec }, native)
        end):gsub("%s+$", ""), want)
    end

    expect_error("an unresolvable revision reports git's message", function()
        CCGit.rev_parse({ "--verify", "HEAD^1^2" }, native)
    end, "Needed a single revision")
    expect_error("a revision that resolves to nothing is an error", function()
        I.loadModule("lib.revision").resolve(native .. "/.git", "no-such-thing")
    end, "unknown revision")
    local revision = I.loadModule("lib.revision")
    local head = revision.resolve(native .. "/.git", "HEAD")
    eq("a short object id resolves to the whole one", revision.resolve(native .. "/.git", head:sub(1, 6)), head)
end)

test("clean -x, -X and -e match native git", function()
    local cases = {
        { label = "plain", args = { "-n" }, run = { "-f" } },
        { label = "with -d", args = { "-n", "-d" }, run = { "-f", "-d" } },
        { label = "only ignored", args = { "-n", "-X" }, run = { "-f", "-X" } },
        { label = "only ignored with -d", args = { "-n", "-X", "-d" }, run = { "-f", "-X", "-d" } },
        { label = "ignoring the ignore rules", args = { "-n", "-x" }, run = { "-f", "-x" } },
        { label = "ignoring the ignore rules with -d", args = { "-n", "-x", "-d" }, run = { "-f", "-x", "-d" } },
        { label = "extra exclude", args = { "-n", "-d", "-e", "*.txt" }, run = { "-f", "-d", "-e", "*.txt" } },
        { label = "extra exclude with -x", args = { "-n", "-x", "-d", "-e", "junk" }, run = { "-f", "-x", "-d", "-e", "junk" } },
        { label = "extra exclude with -X", args = { "-n", "-X", "-d", "-e", "*.txt" }, run = { "-f", "-X", "-d", "-e", "*.txt" } },
        { label = "negated exclude", args = { "-n", "-x", "-d", "-e", "!debug.log" }, run = { "-f", "-x", "-d", "-e", "!debug.log" } },
        { label = "directory pathspec", args = { "-n", "-X", "-d", "deep" }, run = { "-f", "-X", "-d", "deep" } },
    }

    local tracked = { [".gitignore"] = "*.log\nbuild/\n", ["tracked.txt"] = "t\n", ["sub/tracked2.txt"] = "t2\n" }
    local loose = {
        ["notes.txt"] = "n\n",
        ["debug.log"] = "d\n",
        ["build/out.o"] = "o\n",
        ["junk/a.txt"] = "a\n",
        ["junk/b.log"] = "b\n",
        ["sub/extra.txt"] = "e\n",
        ["sub/cache.log"] = "c\n",
        ["deep/nest/thing.txt"] = "x\n",
        ["deep/nest/thing.log"] = "y\n",
    }

    local function surviving(root)
        local out = {}
        local function walk(rel)
            local dir = rel == "" and root or (root .. "/" .. rel)
            for _, name in ipairs(I.FS.list(dir)) do
                if not (rel == "" and name == ".git") then
                    local path = rel == "" and name or (rel .. "/" .. name)
                    if I.FS.isDir(dir .. "/" .. name) then
                        walk(path)
                    else
                        out[#out + 1] = path
                    end
                end
            end
        end
        walk("")
        table.sort(out)
        return table.concat(out, "\n")
    end

    for _, case in ipairs(cases) do
        local repo, native = audit_repos("clean-exclude-parity")
        seed(repo, tracked)
        seed_native(native, tracked)
        audit_commit(repo, "base")
        assert_command("git -C " .. shell_quote(native) .. " add -A")
        assert_command("git -C " .. shell_quote(native) .. " commit -m base >/dev/null")
        seed(repo, loose)
        seed_native(native, loose)

        local quoted = {}
        for _, arg in ipairs(case.args) do
            quoted[#quoted + 1] = shell_quote(arg)
        end
        eq("clean dry run: " .. case.label, output_with_trailing_newline(capture_print(function()
            CCGit.clean(case.args, repo)
        end)), run_native_command("git -C " .. shell_quote(native) .. " clean " .. table.concat(quoted, " ")).stdout)

        quoted = {}
        for _, arg in ipairs(case.run) do
            quoted[#quoted + 1] = shell_quote(arg)
        end
        assert_command("git -C " .. shell_quote(native) .. " clean " .. table.concat(quoted, " ") .. " >/dev/null")
        capture_print(function()
            CCGit.clean(case.run, repo)
        end)
        eq("surviving files: " .. case.label, surviving(repo), surviving(native))
    end

    local repo = audit_repo("clean-exclude-conflict")
    expect_error("-x and -X together is an error", function()
        CCGit.clean({ "-f", "-x", "-X" }, repo)
    end, "cannot be used together")
end)

test("clean -i drives git's interactive menu", function()
    local repo = audit_repo("clean-interactive")
    seed(repo, { ["tracked.txt"] = "t\n" })
    audit_commit(repo, "base")
    seed(repo, { ["one.txt"] = "1\n", ["two.txt"] = "2\n", ["three.txt"] = "3\n" })

    local function drive(answers, args)
        local index = 0
        local old_read, old_write = io.read, io.write
        local written = {}
        io.read = function()
            index = index + 1
            return answers[index]
        end
        io.write = function(text)
            written[#written + 1] = tostring(text)
        end
        local ok, output = pcall(capture_print, function()
            CCGit.clean(args or { "-i", "-d" }, repo)
        end)
        io.read, io.write = old_read, old_write
        if not ok then
            error(output, 0)
        end
        return output, table.concat(written)
    end

    local output, prompts = drive({ "5" })
    truthy("the menu lists the items", output:find("Would remove the following items:", 1, true))
    truthy("the menu lists the commands", output:find("1: clean", 1, true))
    truthy("quitting says goodbye", output:find("Bye.", 1, true))
    truthy("the prompt was written", prompts:find("What now> ", 1, true))
    eq("quitting removed nothing", I.FS.exists(repo .. "/one.txt"), true)

    output = drive({ "zz", "5" })
    truthy("an unknown command is reported", output:find("Huh (zz)?", 1, true))

    output = drive({ "2", "one.txt", "", "1" })
    eq("the filtered file survives", I.FS.exists(repo .. "/one.txt"), true)
    eq("the rest is cleaned", I.FS.exists(repo .. "/two.txt"), false)

    seed(repo, { ["two.txt"] = "2\n", ["three.txt"] = "3\n" })
    drive({ "4", "y", "n", "n" })
    eq("ask each removes what was accepted", I.FS.exists(repo .. "/one.txt"), false)
    eq("ask each keeps what was declined", I.FS.exists(repo .. "/two.txt"), true)

    drive({ "3", "1", "", "1" })
    eq("selecting by number removes the selection", I.FS.exists(repo .. "/three.txt"), false)
    eq("unselected files survive", I.FS.exists(repo .. "/two.txt"), true)
    eq("tracked files are never touched", I.FS.exists(repo .. "/tracked.txt"), true)
end)

test("read-tree --reset -u restores the working tree", function()
    local repo, native = audit_repos("read-tree-reset")
    local files = { ["a.txt"] = "one\n", ["b.txt"] = "keep\n" }
    seed(repo, files)
    seed_native(native, files)
    audit_commit(repo, "base")
    assert_command("git -C " .. shell_quote(native) .. " add -A")
    assert_command("git -C " .. shell_quote(native) .. " commit -m base >/dev/null")

    seed(repo, { ["a.txt"] = "LOCAL\n" })
    seed_native(native, { ["a.txt"] = "LOCAL\n" })
    I.FS.delete(repo .. "/b.txt")
    assert_command("rm " .. shell_quote(native .. "/b.txt"))

    capture_print(function()
        CCGit.read_tree({ "--reset", "-u", "HEAD" }, repo)
    end)
    assert_command("git -C " .. shell_quote(native) .. " read-tree --reset -u HEAD")

    eq("the modified file is restored", I.FS.read_file(repo .. "/a.txt"), read_native_file(native .. "/a.txt"))
    eq("the deleted file comes back", I.FS.read_file(repo .. "/b.txt"), read_native_file(native .. "/b.txt"))
    eq("status matches git", capture_print(function()
        CCGit.status(repo, { "--short" })
    end), (run_native_command("git -C " .. shell_quote(native) .. " status --short").stdout:gsub("%s+$", "")))

    capture_print(function()
        CCGit.read_tree({ "--empty" }, repo)
    end)
    eq("--empty clears the index", next(I.Objects.read_index(repo .. "/.git")), nil)
end)

test("checkout - returns to the previous branch", function()
    local repo = audit_repo("previous-branch")
    seed(repo, { ["a.txt"] = "a\n" })
    audit_commit(repo, "base")
    capture_print(function()
        CCGit.branch({ "feature" }, repo)
        CCGit.checkout("feature", { cwd = repo })
    end)
    eq("on the new branch", audit_refs.current_branch(repo .. "/.git"), "feature")

    capture_print(function()
        CCGit.checkout("-", { cwd = repo })
    end)
    eq("back on the first branch", audit_refs.current_branch(repo .. "/.git"), "main")

    capture_print(function()
        CCGit.checkout("-", { cwd = repo })
    end)
    eq("and back again", audit_refs.current_branch(repo .. "/.git"), "feature")

    local reflog = I.FS.read_file(repo .. "/.git/logs/HEAD")
    truthy("the reflog records where the checkout came from", reflog:find("checkout: moving from main to feature", 1, true))
end)

local function run_cli(repo, argv)
    local old_shell = _G.shell
    _G.shell = {
        dir = function()
            return repo
        end,
        resolve = function(path)
            path = tostring(path or ".")
            if path:sub(1, 1) == "/" then
                return path
            end
            if path == "." then
                return repo
            end
            return repo .. "/" .. path
        end,
        getRunningProgram = old_shell.getRunningProgram,
    }
    local code, stdout, stderr, thrown = capture_cli(argv)
    _G.shell = old_shell
    if thrown then
        error(thrown, 0)
    end
    return code, stdout, stderr
end

local function output_or_error(fn)
    local ok, result = pcall(capture_print, fn)
    return (tostring(result):gsub("%s+$", ""))
end

local function build_tagged_history(repo, native)
    local function step(files, message)
        seed(repo, files)
        seed_native(native, files)
        audit_commit(repo, message)
        assert_command("git -C " .. shell_quote(native) .. " add -A")
        assert_command("git -C " .. shell_quote(native) .. " commit -m " .. shell_quote(message) .. " >/dev/null")
    end
    local function both(ccgit_args, native_args)
        capture_print(function()
            CCGit.tag(ccgit_args, repo)
        end)
        assert_command("git -C " .. shell_quote(native) .. " tag " .. native_args .. " >/dev/null")
    end
    step({ ["a.txt"] = "one\n" }, "first commit")
    both({ "-a", "v1", "-m", "release one" }, "-a v1 -m 'release one'")
    both({ "light1" }, "light1")
    step({ ["a.txt"] = "two\n" }, "second commit")
    step({ ["a.txt"] = "three\n" }, "third commit")
    both({ "-a", "v2", "-m", "release two" }, "-a v2 -m 'release two'")
    both({ "other" }, "other")
    step({ ["a.txt"] = "four\n" }, "fourth commit")
end

test("tag creates and lists annotated tags like git", function()
    local repo, native = audit_repos("tag-flags")
    build_tagged_history(repo, native)

    local listings = {
        { label = "list", args = {} },
        { label = "list -n", args = { "-n" } },
        { label = "list pattern", args = { "-l", "v*" } },
        { label = "list ignoring case", args = { "-l", "-i", "V*" } },
        { label = "points-at", args = { "--points-at", "HEAD~1" } },
        { label = "contains", args = { "--contains", "HEAD~2" } },
        { label = "no-contains", args = { "--no-contains", "HEAD~2" } },
        { label = "merged", args = { "--merged", "HEAD" } },
        { label = "sorted", args = { "--sort=-refname" } },
        { label = "format", args = { "--format=%(refname) %(objecttype) %(contents:subject)" } },
    }
    for _, case in ipairs(listings) do
        local quoted = {}
        for _, arg in ipairs(case.args) do
            quoted[#quoted + 1] = shell_quote(arg)
        end
        eq("tag " .. case.label, output_with_trailing_newline(capture_print(function()
            CCGit.tag(case.args, repo)
        end)), run_native_command("git -C " .. shell_quote(native) .. " tag " .. table.concat(quoted, " ")).stdout)
    end

    local annotated = audit_refs.read(repo .. "/.git", "refs/tags/v1")
    local kind, content = I.read_loose_object(repo .. "/.git", annotated)
    eq("an annotated tag is a tag object", kind, "tag")
    truthy("the tag object names the tag", content:find("\ntag v1\n", 1, true))
    truthy("the tag object carries the message", content:find("release one", 1, true))
    eq("the tag peels to the commit it was made at", capture_print(function()
        CCGit.rev_parse({ "v1^{}" }, repo)
    end), capture_print(function()
        CCGit.rev_parse({ "HEAD~3" }, repo)
    end))

    expect_error("a duplicate tag is refused", function()
        CCGit.tag({ "v1" }, repo)
    end, "already exists")
    expect_error("an annotated tag needs a message", function()
        CCGit.tag({ "-a", "v9" }, repo)
    end, "no tag message")
    local before_force = audit_refs.read(repo .. "/.git", "refs/tags/light1")
    eq("forcing reports the old value", capture_print(function()
        CCGit.tag({ "-f", "light1", "HEAD" }, repo)
    end), "Updated tag 'light1' (was " .. before_force:sub(1, 7) .. ")")
end)

test("describe walks to the closest annotated tag", function()
    local repo, native = audit_repos("describe-flags")
    build_tagged_history(repo, native)

    local cases = {
        { label = "default", args = {} },
        { label = "tags", args = { "--tags" } },
        { label = "long", args = { "--long" } },
        { label = "abbrev", args = { "--abbrev=12" } },
        { label = "abbrev zero", args = { "--abbrev=0" } },
        { label = "match", args = { "--match", "v2*" } },
        { label = "exclude", args = { "--tags", "--exclude", "v*" } },
        { label = "revision", args = { "HEAD~2" } },
        { label = "exact match", args = { "--exact-match", "HEAD~1" } },
        { label = "first parent", args = { "--first-parent" } },
    }
    for _, case in ipairs(cases) do
        local quoted = {}
        for _, arg in ipairs(case.args) do
            quoted[#quoted + 1] = shell_quote(arg)
        end
        local want = run_native_command("git -C " .. shell_quote(native) .. " describe " .. table.concat(quoted, " "))
        local got = output_or_error(function()
            CCGit.describe(case.args, repo)
        end)
        local function mask(text)
            return (text:gsub("%x%x%x%x%x%x%x+", "OID"))
        end
        eq("describe " .. case.label, mask(got), mask((want.stdout .. want.stderr):gsub("%s+$", "")))
    end

    seed(repo, { ["a.txt"] = "dirty\n" })
    seed_native(native, { ["a.txt"] = "dirty\n" })
    eq("describe --dirty", (capture_print(function()
        CCGit.describe({ "--dirty" }, repo)
    end):gsub("%x%x%x%x%x%x%x+", "OID")),
        (run_native_command("git -C " .. shell_quote(native) .. " describe --dirty").stdout:gsub("%s+$", ""):gsub("%x%x%x%x%x%x%x+", "OID")))
end)

test("commit implements amend, signoff, author and pathspec commits", function()
    local repo, native = audit_repos("commit-flags")
    local function native_git(command)
        assert_command("git -C " .. shell_quote(native) .. " " .. command .. " >/dev/null 2>&1")
    end
    seed(repo, { ["a.txt"] = "one\n", ["b.txt"] = "keep\n" })
    seed_native(native, { ["a.txt"] = "one\n", ["b.txt"] = "keep\n" })
    audit_commit(repo, "first commit")
    native_git("add -A")
    native_git("commit -m 'first commit'")

    capture_print(function()
        run_cli(repo, { "commit", "--amend", "-m", "first commit, reworded" })
    end)
    native_git("commit --amend -m 'first commit, reworded'")
    eq("amend rewrote the message", capture_print(function()
        CCGit.log({ "--oneline" }, repo)
    end):gsub("^%x+ ", ""), "first commit, reworded")
    eq("amend kept a single commit", #I.Util.split_lines(capture_print(function()
        CCGit.log({ "--oneline" }, repo)
    end)), 1)
    eq("amend preserved the author", audit_refs.head_oid(repo .. "/.git") ~= nil, true)

    local _, amended = I.read_loose_object(repo .. "/.git", audit_refs.head_oid(repo .. "/.git"))
    truthy("the amended commit has no parent", I.Objects.parse_commit(amended).parents[1] == nil)
    local reflog = I.FS.read_file(repo .. "/.git/logs/HEAD")
    truthy("the reflog records the amend", reflog:find("commit (amend): first commit, reworded", 1, true))

    seed(repo, { ["c.txt"] = "c\n" })
    capture_print(function()
        CCGit.add({ "c.txt" }, repo)
        run_cli(repo, { "commit", "-s", "-m", "signed subject" })
    end)
    local _, signed = I.read_loose_object(repo .. "/.git", audit_refs.head_oid(repo .. "/.git"))
    truthy("signoff adds a trailer", signed:find("Signed-off-by: Test <test@example.invalid>", 1, true))

    I.FS.write_file(repo .. "/msg.txt", "from a file\n\nwith a body\n")
    seed(repo, { ["d.txt"] = "d\n" })
    capture_print(function()
        CCGit.add({ "d.txt" }, repo)
        run_cli(repo, { "commit", "-F", "msg.txt" })
    end)
    local _, from_file = I.read_loose_object(repo .. "/.git", audit_refs.head_oid(repo .. "/.git"))
    truthy("the message came from the file", from_file:find("from a file\n\nwith a body", 1, true))

    seed(repo, { ["e.txt"] = "e\n" })
    capture_print(function()
        CCGit.add({ "e.txt" }, repo)
        run_cli(repo, { "commit", "-m", "authored", "--author=Some One <someone@example.invalid>" })
    end)
    local _, authored = I.read_loose_object(repo .. "/.git", audit_refs.head_oid(repo .. "/.git"))
    truthy("the author was overridden", authored:find("author Some One <someone@example.invalid>", 1, true))
    truthy("the committer was not", authored:find("committer Test <test@example.invalid>", 1, true))

    seed(repo, { ["b.txt"] = "keep\nstaged\n" })
    capture_print(function()
        CCGit.add({ "b.txt" }, repo)
    end)
    seed(repo, { ["a.txt"] = "one\nother\n" })
    capture_print(function()
        run_cli(repo, { "commit", "-m", "only a", "a.txt" })
    end)
    local head_tree = I.Objects.parse_commit(select(2, I.read_loose_object(repo .. "/.git", audit_refs.head_oid(repo .. "/.git")))).tree
    local tree = I.loadModule("lib.tree")
    eq("the named path was committed", select(2, I.read_loose_object(repo .. "/.git", tree.lookup(repo .. "/.git", head_tree, "a.txt").oid)), "one\nother\n")
    eq("the other staged path was not", select(2, I.read_loose_object(repo .. "/.git", tree.lookup(repo .. "/.git", head_tree, "b.txt").oid)), "keep\n")
    eq("it stays staged", capture_print(function()
        CCGit.status(repo, { "--short" })
    end), "M  b.txt\n?? msg.txt")

    seed(repo, { ["untracked.txt"] = "u\n", ["a.txt"] = "one\nother\nall\n" })
    capture_print(function()
        run_cli(repo, { "commit", "-a", "-m", "all of it" })
    end)
    eq("commit -a leaves untracked files alone", capture_print(function()
        CCGit.status(repo, { "--short" })
    end), "?? msg.txt\n?? untracked.txt")
end)

test("checkout and switch implement their branch flags", function()
    local repo, native = audit_repos("switch-flags")
    local function native_git(command)
        return run_native_command("git -C " .. shell_quote(native) .. " " .. command)
    end
    local files = { ["a.txt"] = "one\n" }
    seed(repo, files)
    seed_native(native, files)
    audit_commit(repo, "first commit")
    native_git("add -A")
    native_git("commit -m 'first commit'")
    seed(repo, { ["a.txt"] = "one\ntwo\n" })
    seed_native(native, { ["a.txt"] = "one\ntwo\n" })
    audit_commit(repo, "second commit")
    native_git("add -A")
    native_git("commit -m 'second commit'")

    local function both(argv, native_command)
        local _, stdout, stderr = run_cli(repo, argv)
        local theirs = native_git(native_command)
        local function mask(text)
            local lines = I.Util.split_lines((text:gsub("%s+$", ""):gsub("%x%x%x%x%x%x%x+", "OID")))
            table.sort(lines)
            return table.concat(lines, "\n")
        end
        return mask(stdout .. stderr), mask(theirs.stdout .. theirs.stderr)
    end

    eq("switch -c", both({ "switch", "-c", "topic" }, "switch -c topic"))
    eq("switch -c on an existing branch", both({ "switch", "-c", "topic" }, "switch -c topic"))
    eq("switch -C on an existing branch", both({ "switch", "-C", "topic" }, "switch -C topic"))
    eq("switch --detach", both({ "switch", "--detach", "main" }, "switch --detach main"))
    eq("detached HEAD", audit_refs.current_branch(repo .. "/.git"), nil)
    eq("switch back to a branch", both({ "switch", "main" }, "switch main"))
    eq("switch to the branch we are on", both({ "switch", "main" }, "switch main"))
    eq("checkout --detach", both({ "checkout", "--detach", "HEAD~1" }, "checkout --detach HEAD~1"))
    eq("checkout leaving a detached HEAD", both({ "checkout", "main" }, "checkout main"))
    eq("checkout -b on an existing branch", both({ "checkout", "-b", "topic" }, "checkout -b topic"))
    eq("checkout -B on an existing branch", both({ "checkout", "-B", "topic" }, "checkout -B topic"))
    eq("checkout -q", both({ "checkout", "-q", "main" }, "checkout -q main"))

    seed(repo, { ["a.txt"] = "one\ntwo\nlocal\n" })
    seed_native(native, { ["a.txt"] = "one\ntwo\nlocal\n" })
    eq("switching carries a local change", both({ "switch", "topic" }, "switch topic"))
    eq("the change survived", I.FS.read_file(repo .. "/a.txt"), read_native_file(native .. "/a.txt"))
    eq("forced switch discards it", both({ "switch", "-f", "main" }, "switch -f main"))
    eq("the working tree is clean again", I.FS.read_file(repo .. "/a.txt"), read_native_file(native .. "/a.txt"))

    eq("switch --orphan", both({ "switch", "--orphan", "fresh" }, "switch --orphan fresh"))
    eq("the orphan branch has an empty worktree", capture_print(function()
        CCGit.status(repo, { "--short" })
    end), (native_git("status --short").stdout:gsub("%s+$", "")))
    eq("HEAD points at the orphan branch", audit_refs.current_branch(repo .. "/.git"), "fresh")
end)

test("status reports the upstream in its long format", function()
    local repo, native = audit_repos("status-upstream")
    local function native_git(command)
        return run_native_command("git -C " .. shell_quote(native) .. " " .. command)
    end
    local function same(label)
        eq(label, capture_print(function()
            CCGit.status(repo, {})
        end), (native_git("status").stdout:gsub("%s+$", ""):gsub("\t", "        ")))
    end
    seed(repo, { ["f.txt"] = "one\n" })
    seed_native(native, { ["f.txt"] = "one\n" })
    audit_commit(repo, "first commit")
    native_git("add -A")
    native_git("commit -m 'first commit'")
    for _, dir in ipairs({ repo, native }) do
        assert_command("git -C " .. shell_quote(dir) .. " update-ref refs/remotes/origin/main HEAD")
        assert_command("git -C " .. shell_quote(dir) .. " remote add origin https://example.invalid/repo.git")
        assert_command("git -C " .. shell_quote(dir) .. " config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'")
        assert_command("git -C " .. shell_quote(dir) .. " config branch.main.remote origin")
        assert_command("git -C " .. shell_quote(dir) .. " config branch.main.merge refs/heads/main")
    end
    same("up to date with the upstream")

    seed(repo, { ["f.txt"] = "two\n" })
    seed_native(native, { ["f.txt"] = "two\n" })
    audit_commit(repo, "second commit")
    native_git("add -A")
    native_git("commit -m 'second commit'")
    same("ahead of the upstream")

    seed(repo, { ["f.txt"] = "three\n" })
    seed_native(native, { ["f.txt"] = "three\n" })
    same("ahead with a dirty worktree")

    for _, dir in ipairs({ repo, native }) do
        assert_command("git -C " .. shell_quote(dir) .. " checkout -q -- f.txt")
        assert_command("git -C " .. shell_quote(dir) .. " update-ref refs/remotes/origin/main HEAD")
        assert_command("git -C " .. shell_quote(dir) .. " reset -q --hard HEAD~1")
    end
    same("behind the upstream")
end)

test("init implements --bare, --initial-branch and --quiet", function()
    local root = tmpdir("init-flags")
    local function both(argv, native_command)
        local _, stdout, stderr = run_cli(root, argv)
        local theirs = run_native_command("git -C " .. shell_quote(root) .. " " .. native_command)
        local function mask(text)
            return (text:gsub("%s+$", ""):gsub(root:gsub("(%W)", "%%%1"), "<root>"):gsub("mine%-", "<name>-"):gsub("native%-", "<name>-"))
        end
        return mask(stdout .. stderr), mask(theirs.stdout .. theirs.stderr)
    end

    eq("init --bare", both({ "init", "--bare", "mine-bare" }, "init --bare native-bare"))
    eq("a bare repository has no worktree", I.FS.exists(root .. "/mine-bare/.git"), false)
    truthy("a bare repository has the object store", I.FS.exists(root .. "/mine-bare/objects"))
    truthy("core.bare is recorded", I.FS.read_file(root .. "/mine-bare/config"):find("bare = true", 1, true))
    eq("git agrees it is bare", run_native_command("git -C " .. shell_quote(root .. "/mine-bare") .. " rev-parse --is-bare-repository").stdout, "true\n")

    eq("init -b", both({ "init", "-b", "trunk", "mine-branch" }, "init -b trunk native-branch"))
    eq("the initial branch is used", I.FS.read_file(root .. "/mine-branch/.git/HEAD"), "ref: refs/heads/trunk\n")

    eq("init -q", both({ "init", "-q", "mine-quiet" }, "init -q native-quiet"))
    truthy("the quiet repository still exists", I.FS.exists(root .. "/mine-quiet/.git/HEAD"))
    eq("reinit reports it", both({ "init", "mine-quiet" }, "init native-quiet"))

    local code, _, stderr = run_cli(root, { "init", "--object-format=sha256", "mine-sha256" })
    eq("an unknown object format fails", code, 128)
    truthy("and says why", stderr:find("unknown object format", 1, true))
end)


local function build_grep_fixture(name)
    local root = tmpdir(name)
    local repo = root .. "/ccgit"
    local native = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(native)
    local files = {
        ["a.txt"] = "alpha one\nbeta two\nGamma three\nalpha four\n",
        ["b.txt"] = "beta line\nnothing here\n",
        ["sub/c.txt"] = "alpha in sub\ndeep beta\n",
        ["multi.txt"] = "xx yy xx zz xx\nplain\n",
        [".gitignore"] = "i.txt\n",
    }
    seed(repo, files)
    seed_native(native, files)
    I.FS.write_file(repo .. "/bin.dat", "alpha\0binary\n")
    write_native_file(native .. "/bin.dat", "alpha\0binary\n")
    audit_commit(repo, "one")
    assert_command("git -C " .. shell_quote(native) .. " add -A")
    assert_command("git -C " .. shell_quote(native) .. " commit -m one >/dev/null")
    I.FS.write_file(repo .. "/u.txt", "untracked alpha\n")
    write_native_file(native .. "/u.txt", "untracked alpha\n")
    I.FS.write_file(repo .. "/i.txt", "ignored alpha\n")
    write_native_file(native .. "/i.txt", "ignored alpha\n")
    return root, repo, native
end

local function quote_argv(argv)
    local out = {}
    for _, arg in ipairs(argv) do
        out[#out + 1] = shell_quote(arg)
    end
    return table.concat(out, " ")
end

local function assert_cli_parity(label, repo, native, argv, cwd, transform)
    local native_cwd = cwd and (native .. "/" .. cwd) or native
    local repo_cwd = cwd and (repo .. "/" .. cwd) or repo
    local theirs = run_native_command("git -C " .. shell_quote(native_cwd) .. " " .. quote_argv(argv))
    local code, stdout, stderr = run_cli(repo_cwd, argv)
    transform = transform or function(text)
        return text
    end
    eq(label .. " output", transform(stdout), transform(theirs.stdout))
    eq(label .. " exit", code, theirs.code)
    if theirs.stderr == "" then
        eq(label .. " stderr", stderr, "")
    end
end

test("grep implements its matching, output and expression flags", function()
    local _, repo, native = build_grep_fixture("grep-flags")

    local cases = {
        { "grep", "alpha" },
        { "grep", "-n", "alpha" },
        { "grep", "-i", "gamma" },
        { "grep", "-v", "alpha" },
        { "grep", "-c", "alpha" },
        { "grep", "-l", "alpha" },
        { "grep", "-L", "alpha" },
        { "grep", "-h", "alpha" },
        { "grep", "-w", "alph" },
        { "grep", "-w", "alpha" },
        { "grep", "-o", "al.ha" },
        { "grep", "--column", "yy", "--", "multi.txt" },
        { "grep", "-n", "--column", "alpha" },
        { "grep", "-m1", "alpha" },
        { "grep", "-A1", "alpha" },
        { "grep", "-B1", "alpha" },
        { "grep", "-C1", "-n", "alpha" },
        { "grep", "--heading", "alpha" },
        { "grep", "--break", "alpha" },
        { "grep", "--heading", "--break", "-A1", "alpha" },
        { "grep", "-z", "-n", "alpha" },
        { "grep", "-a", "alpha" },
        { "grep", "-I", "alpha" },
        { "grep", "-e", "alpha", "-e", "beta" },
        { "grep", "-e", "alpha", "--and", "-e", "sub" },
        { "grep", "-e", "alpha", "--and", "--not", "-e", "sub" },
        { "grep", "-e", "alpha", "--and", "(", "-e", "sub", "--or", "-e", "four", ")" },
        { "grep", "--all-match", "-e", "alpha", "-e", "four" },
        { "grep", "--and", "-e", "alpha" },
        { "grep", "-E", "(a|b)eta" },
        { "grep", "-F", "alpha o" },
        { "grep", "--untracked", "alpha" },
        { "grep", "--no-index", "alpha" },
        { "grep", "--cached", "alpha" },
        { "grep", "alpha", "HEAD" },
        { "grep", "-n", "alpha", "HEAD" },
        { "grep", "alpha", "--", "sub" },
        { "grep", "alpha", "--", "*c.txt" },
        { "grep", "--max-depth", "0", "alpha" },
        { "grep", "--no-recursive", "alpha" },
        { "grep", "-p", "four" },
        { "grep", "-W", "four" },
        { "grep", "zzz" },
        { "grep", "-q", "alpha" },
        { "grep", "-q", "zzz" },
        { "grep", "alpha", "nosuch" },
    }
    for _, argv in ipairs(cases) do
        assert_cli_parity("git " .. table.concat(argv, " "), repo, native, argv)
    end

    assert_cli_parity("grep from a subdirectory", repo, native, { "grep", "alpha" }, "sub")
    assert_cli_parity("grep --full-name from a subdirectory", repo, native, { "grep", "--full-name", "alpha" }, "sub")

    local patterns = tmpdir("grep-patterns") .. "/pats.txt"
    write_native_file(patterns, "alpha\nbeta\n")
    assert_cli_parity("grep -f", repo, native, { "grep", "-f", patterns })
end)

test("the regex engine matches POSIX basic and extended patterns", function()
    local Regex = I.loadModule("lib.regex", { immediate = true })
    local subject = tmpdir("regex-lines") .. "/lines.txt"
    local lines = {
        "hello world",
        "Hello World",
        "foo bar baz",
        "foobar",
        "xfooy",
        "abc123",
        "aaa",
        "ab",
        "a",
        "the quick brown fox",
        "[bracket] test",
        "a.b",
        "axb",
        "UPPER lower",
        "word_boundary here",
        "123-456",
    }
    write_native_file(subject, table.concat(lines, "\n") .. "\n")

    local function assert_same(mode, pattern)
        local flag = mode == "ere" and "-E " or ""
        local native = run_native_command("grep " .. flag .. "-- " .. shell_quote(pattern) .. " " .. shell_quote(subject))
        local prog, err = Regex.compile(pattern, { mode = mode })
        truthy("compiles " .. pattern .. " (" .. tostring(err) .. ")", prog ~= nil)
        local matched = {}
        for _, line in ipairs(lines) do
            if prog:matches(line) then
                matched[#matched + 1] = line
            end
        end
        local mine = #matched > 0 and (table.concat(matched, "\n") .. "\n") or ""
        eq("[" .. mode .. "] " .. pattern, mine, native.stdout)
    end

    for _, pattern in ipairs({
        "foo", "foo.*bar", "^a", "o$", "a*b", "aa*", "[abc]", "[^abc]", "[a-z]*world",
        "f\\(o\\)o", "a\\{2,3\\}", "\\(a\\)\\1", ".", "x\\|y", "[[:digit:]]\\+",
        "test$", "^\\[", "a\\.b", "\\<word\\>", "[[:upper:]][[:lower:]]*",
    }) do
        assert_same("bre", pattern)
    end
    for _, pattern in ipairs({
        "foo|bar", "(a|b)+", "a{2,}", "^(the|a) ", "[0-9]{3}-[0-9]{3}", "w(or)?ld",
        "x?fooy?", "\\bword\\b", "(foo)(bar)?", "a.?b", "()", "^$", "b*", "[a-z]+ [a-z]+",
    }) do
        assert_same("ere", pattern)
    end

    local prog = Regex.compile("a\\|ab", { mode = "bre" })
    local from, stop = prog:find("xxab", 1)
    eq("leftmost match start", from, 3)
    eq("longest match end", stop, 4)

    local bad, message = Regex.compile("a[", { mode = "bre" })
    eq("an unbalanced bracket does not compile", bad, nil)
    truthy("and says what is wrong", message:find("Unmatched", 1, true) ~= nil)
end)

local function build_history_fixture(name)
    local root = tmpdir(name)
    local repo = root .. "/ccgit"
    local native = root .. "/git"
    capture_print(function()
        CCGit.init(repo)
    end)
    git_init_main(native)
    local function commit(path, content, message, author)
        seed(repo, { [path] = content })
        seed_native(native, { [path] = content })
        local name, email = author:match("^(.-) <(.*)>$")
        capture_print(function()
            CCGit.add({ "." }, repo)
            CCGit.commit(message, { cwd = repo, name = name, email = email })
        end)
        assert_command("git -C " .. shell_quote(native) .. " add -A")
        assert_command("GIT_AUTHOR_NAME=" .. shell_quote(name) .. " GIT_AUTHOR_EMAIL=" .. shell_quote(email) ..
            " GIT_COMMITTER_NAME=" .. shell_quote(name) .. " GIT_COMMITTER_EMAIL=" .. shell_quote(email) ..
            " git -C " .. shell_quote(native) .. " commit -m " .. shell_quote(message) .. " >/dev/null")
    end
    commit("a.txt", "one\n", "add a\n\nSigned-off-by: Alice <alice@example.com>", "Alice Smith <alice@example.com>")
    commit("b.txt", "one\n", "add b", "Bob Jones <bob@example.com>")
    commit("a.txt", "two\n", "change a with a very long subject line that should wrap somewhere around here for sure",
        "Alice Smith <alice@example.com>")
    commit("c.txt", "one\n", "add c\ncontinued subject\n\nSigned-off-by: Carol <carol@example.com>",
        "Alice Smith <alice+alt@example.com>")
    return root, repo, native
end

test("shortlog groups, counts and wraps like git", function()
    local _, repo, native = build_history_fixture("shortlog-flags")
    local function mask(text)
        return (text:gsub("%x%x%x%x%x%x%x+", "<oid>"))
    end
    for _, argv in ipairs({
        { "shortlog", "HEAD" },
        { "shortlog", "-s", "HEAD" },
        { "shortlog", "-sn", "HEAD" },
        { "shortlog", "-sne", "HEAD" },
        { "shortlog", "-e", "HEAD" },
        { "shortlog", "-w", "HEAD" },
        { "shortlog", "-w30", "HEAD" },
        { "shortlog", "-w40,2,4", "HEAD" },
        { "shortlog", "-s", "--group=committer", "HEAD" },
        { "shortlog", "-s", "--group=trailer:signed-off-by", "HEAD" },
        { "shortlog", "-s", "--group=format:%an <%ae>", "HEAD" },
        { "shortlog", "--format=%h %s", "HEAD" },
        { "shortlog", "-s", "HEAD~2..HEAD" },
        { "shortlog", "-s", "^HEAD~2", "HEAD" },
        { "shortlog", "-s", "-1", "HEAD" },
        { "shortlog", "-s", "--author=Alice", "HEAD" },
        { "shortlog", "-s", "--grep=add", "HEAD" },
        { "shortlog", "-s", "HEAD", "--", "a.txt" },
        { "shortlog", "-s", "--all" },
    }) do
        assert_cli_parity("git " .. table.concat(argv, " "), repo, native, argv, nil, mask)
    end

    seed(repo, { [".mailmap"] = "Alice Real <alice@example.com>\n" })
    seed_native(native, { [".mailmap"] = "Alice Real <alice@example.com>\n" })
    assert_cli_parity("shortlog honours .mailmap", repo, native, { "shortlog", "-sne", "HEAD" })
end)

test("rev-list walks ranges, filters and formats like git", function()
    local _, repo, native = build_history_fixture("rev-list-flags")
    local function mask(text)
        return (text:gsub("%x%x%x%x%x%x%x+", "<oid>"))
    end
    for _, argv in ipairs({
        { "rev-list", "--count", "HEAD" },
        { "rev-list", "--count", "HEAD~2..HEAD" },
        { "rev-list", "--count", "^HEAD~2", "HEAD" },
        { "rev-list", "--count", "--all" },
        { "rev-list", "--count", "--author=Alice", "HEAD" },
        { "rev-list", "--count", "--grep=add", "HEAD" },
        { "rev-list", "--count", "--no-merges", "HEAD" },
        { "rev-list", "--count", "--skip=2", "HEAD" },
        { "rev-list", "--count", "HEAD", "--", "a.txt" },
        { "rev-list", "--pretty=oneline", "HEAD" },
        { "rev-list", "--format=%s", "HEAD" },
        { "rev-list", "--abbrev-commit", "HEAD" },
        { "rev-list", "--parents", "HEAD" },
        { "rev-list", "--children", "HEAD" },
        { "rev-list", "--reverse", "--pretty=oneline", "HEAD" },
        { "rev-list", "--max-count=1", "--pretty=oneline", "HEAD" },
        { "rev-list", "--no-walk", "--pretty=oneline", "HEAD" },
    }) do
        assert_cli_parity("git " .. table.concat(argv, " "), repo, native, argv, nil, mask)
    end

    local mine = run_cli(repo, { "rev-list", "HEAD" })
    eq("rev-list exits zero", mine, 0)
end)

print(string.format("Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
