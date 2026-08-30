local Command = loadModule("lib.command")
local Help = loadModule("lib.help")

local CLI = {}

function CLI.print_help()
    Help.print()
end

local function has_help_flag(args, cmd)
    for i = 1, #args do
        if args[i] == "--help" then
            return true
        end
        if args[i] == "-h" and (cmd ~= "grep" or #args == 1) then
            return true
        end
    end
    return false
end

local function cwd()
    return shell.resolve(".")
end

function CLI.main(argv, version)
    local cmd = argv[1]
    if not cmd or cmd == "-h" or cmd == "--help" or cmd == "help" then
        CLI.print_help()
        return 0
    end
    if cmd == "--version" or cmd == "version" then
        print("ccgit version " .. version)
        return 0
    end
    if cmd == "gud" then
        print("lmao")
        return 0
    end
    table.remove(argv, 1)
    if has_help_flag(argv, cmd) then
        CLI.print_help()
        return 0
    end
    local handler = Command[cmd]
    if not handler then
        error("git: '" .. tostring(cmd) .. "' is not a git command. See 'git --help'.")
    end
    return handler(argv, { cwd = cwd(), version = version }) or 0
end

return CLI
