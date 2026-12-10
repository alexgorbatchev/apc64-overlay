import AppKit

let args = Array(CommandLine.arguments.dropFirst())
if args.isEmpty || args == ["--passive"] {
    LegacyMigration.run()
    let app = NSApplication.shared
    let delegate = AppDelegate(passiveOnly: args.contains("--passive"))
    app.delegate = delegate
    app.run()
} else {
    CLI.run(args)
}

