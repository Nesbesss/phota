import AppKit

// A game on a card gets a closed box of its own.
if CommandLine.arguments.contains("-arcade") { Arcade.run() }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
