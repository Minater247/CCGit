local CheckRefFormat = {}

function CheckRefFormat.run(args)
    local ref = args[#args]
    if not ref then
        error("usage: git check-ref-format <refname>")
    end
    if ref:find("..", 1, true)
        or ref:find("//", 1, true)
        or ref:match("^/")
        or ref:match("/$")
        or ref:match("%.lock$")
        or ref:match("[ ~^:?*%[\\]")
        or ref:match("@{")
    then
        error("invalid ref format: " .. ref)
    end
end

function CheckRefFormat.cli(argv)
    return CheckRefFormat.run(argv)
end

return CheckRefFormat
