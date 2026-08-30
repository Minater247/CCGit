local Args = loadModule("lib.args")
local Checkout = loadModule("lib.command.checkout")

return function(argv, env)
    local parsed = Args.parse(argv, {
        options = {
            c = "value",
            C = "value",
            create = "value",
            ["force-create"] = "value",
            orphan = "value",
            t = "optional",
            track = "optional",
        },
    })
    local opts = Checkout.options(parsed, env, true)
    local target = parsed.values[1]
    if not target and not opts.new_branch and not opts.orphan then
        error("fatal: missing branch or commit argument", 0)
    end
    return Checkout.run(target, opts)
end
