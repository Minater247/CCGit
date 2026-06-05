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

local function smart_pack_response(pack)
    return I.pkt_line("NAK\n")
        .. I.pkt_line("\2Enumerating objects: 3, done.\n")
        .. I.pkt_line("\1" .. pack)
        .. I.pkt_flush()
end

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
    eq("remote -v", capture_print(function()
        CCGit.remote({ "-v" }, repo)
    end), "origin\thttps://github.com/example/repo (fetch)\norigin\thttps://github.com/example/repo (push)")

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
    truthy("second fetch negotiates existing head", post_bodies[#post_bodies]:find("have " .. head .. "\n", 1, true) ~= nil)
    truthy("second fetch does not repeat new branch", not second_fetch:find("%[new branch%]"))

    capture_print(function()
        CCGit.pull({ "origin" }, repo, { transport = transport, quiet = true })
    end)
    truthy("pull negotiates existing head", post_bodies[#post_bodies]:find("have " .. head .. "\n", 1, true) ~= nil)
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
    eq("private pull post auth", post_headers[2].Authorization, "Basic YWxpY2U6dG9rZW4=")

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
    assert_native_parity("status --porcelain", repo, git_repo, "status --porcelain", function()
        CCGit.status(repo, { "--porcelain" })
    end)
    assert_native_parity("status --porcelain=v1", repo, git_repo, "status --porcelain=v1", function()
        CCGit.status(repo, { "--porcelain=v1" })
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

test("status does not hash tracked files with same-size stat changes", function()
    local repo = tmpdir("status-stat-same-size")
    capture_print(function()
        CCGit.init(repo)
    end)
    I.FS.write_file(repo .. "/file.txt", "abcd\n")
    CCGit.add({ "file.txt" }, repo)
    CCGit.commit("initial", { cwd = repo })
    assert_command("sleep 1")
    I.FS.write_file(repo .. "/file.txt", "wxyz\n")

    local old_read_file = I.FS.read_file
    I.FS.read_file = function(path)
        if path == repo .. "/file.txt" then
            error("status hashed same-size stat change")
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
    assert_native_parity("hash-object file", repo, repo, "hash-object file.txt", function()
        CCGit.hash_object({ "file.txt" }, repo)
    end)
    assert_native_parity("rev-list --max-count=1 HEAD", repo, repo, "rev-list --max-count=1 HEAD", function()
        CCGit.rev_list({ "--max-count=1", "HEAD" }, repo)
    end)
    assert_native_parity("symbolic-ref HEAD", repo, repo, "symbolic-ref HEAD", function()
        CCGit.symbolic_ref({ "HEAD" }, repo)
    end)

    local commit_tree_oid = capture_print(function()
        CCGit.commit_tree({ tree, "-p", head, "-m", "manual" }, repo)
    end)
    local native_commit_tree = run_native_command("git -C " .. shell_quote(repo) .. " cat-file -p " .. commit_tree_oid)
    eq("commit-tree native readable exit", native_commit_tree.code, 0)
    truthy("commit-tree message", native_commit_tree.stdout:find("manual", 1, true))

    CCGit.update_ref({ "refs/heads/manual", commit_tree_oid }, repo)
    assert_native_parity("for-each-ref format", repo, repo, "for-each-ref --format='%(objectname) %(refname)' refs/heads", function()
        CCGit.for_each_ref({ "--format=%(objectname) %(refname)", "refs/heads" }, repo)
    end)
    CCGit.tag({ "v1", head }, repo)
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
    truthy("ls-files stage", capture_print(function()
        CCGit.ls_files({ "-s" }, repo)
    end):find("100644", 1, true))

    I.FS.write_file(repo .. "/file.txt", "changed\n")
    CCGit.restore({ "file.txt" }, repo)
    eq("restore working tree", I.FS.read_file(repo .. "/file.txt"), "one\n")

    CCGit.mv({ "move.txt", "renamed.txt" }, repo)
    eq("mv old removed", I.FS.exists(repo .. "/move.txt"), false)
    eq("mv new content", I.FS.read_file(repo .. "/renamed.txt"), "move\n")
    truthy("mv index updated", capture_print(function()
        CCGit.ls_files({}, repo)
    end):find("renamed.txt", 1, true))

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

    I.FS.write_file(repo .. "/file.txt", "one\nneedle\n")
    CCGit.add({ "file.txt" }, repo)
    eq("grep", capture_print(function()
        CCGit.grep({ "needle" }, repo)
    end), "file.txt:needle")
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
    truthy("native packed tag", native.stdout:find("refs/tags/v1", 1, true))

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
    eq("stash removed untracked snapshot", I.FS.exists(repo .. "/scratch.txt"), false)
    truthy("stash list", capture_print(function()
        CCGit.stash({ "list" }, repo)
    end):find("stash@{0}", 1, true))
    capture_print(function()
        CCGit.stash({ "apply" }, repo)
    end)
    eq("stash apply tracked", I.FS.read_file(repo .. "/base.txt"), "stashed\n")
    eq("stash apply untracked", I.FS.read_file(repo .. "/scratch.txt"), "scratch\n")
    capture_print(function()
        CCGit.stash({ "pop" }, repo)
    end)
    eq("stash pop drops ref", I.FS.exists(repo .. "/.git/refs/stash"), false)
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

    CCGit.tag({ "v-topic", "HEAD" }, repo)
    eq("describe exact tag", capture_print(function()
        CCGit.describe({ "HEAD" }, repo)
    end), "v-topic")
    CCGit.tag({ "-d", "v-topic" }, repo)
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
    expect_error("invalid ref", function()
        CCGit.check_ref_format({ "refs/heads/bad..name" })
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
    I.FS.write_file(repo .. "/tracked.txt", "new\n")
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

print(string.format("Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
