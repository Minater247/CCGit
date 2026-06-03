local Checkout = loadModule("lib.command.checkout")

return function(argv, env)
    Checkout.run(argv[1], { cwd = env.cwd })
end
