import AppKit
import LibretroPlayerLib

// Plays one game in one libretro core, then exits. Mamer starts it as a
// separate process so a crashing core cannot take the library down with it.

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("MamerPlayer: \(message)\n".utf8))
    exit(EXIT_FAILURE)
}

let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Mamer/Player", isDirectory: true)

let options: PlayerOptions
do {
    options = try PlayerOptions(arguments: Array(CommandLine.arguments.dropFirst()), support: support)
} catch {
    fail("\(error.localizedDescription)\n\(PlayerOptions.usage)")
}

let session: LibretroSession
do {
    session = try LibretroSession(options: options)
} catch {
    fail(error.localizedDescription)
}

let app = NSApplication.shared
let delegate: PlayerAppDelegate
do {
    delegate = PlayerAppDelegate(
        player: try GamePlayer(session: session, options: options),
        title: options.game.deletingPathExtension().lastPathComponent,
        windowed: options.windowed
    )
} catch {
    fail(error.localizedDescription)
}
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
