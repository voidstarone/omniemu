import AppKit
import FileAccess
import LibretroPlayerLib
import PlayerControl

// Plays one game in one libretro core, then exits. Mamer starts it as a
// separate process so a crashing core cannot take the library down with it.

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("MamerPlayer: \(message)\n".utf8))
    exit(EXIT_FAILURE)
}

let disk = FileSystemImpl()

do {
    if let question = try CoreQuestion(arguments: Array(CommandLine.arguments.dropFirst())) {
        try question.answer(disk: disk, unpacker: GameArchiveUnpackerImpl()) { print($0) }
        exit(EXIT_SUCCESS)
    }
} catch {
    fail(error.localizedDescription)
}

let support = disk.applicationSupportDirectory
    .appendingPathComponent("Mamer/Player", isDirectory: true)

let options: PlayerOptions
do {
    options = try PlayerOptions(arguments: Array(CommandLine.arguments.dropFirst()), support: support)
} catch {
    fail("\(error.localizedDescription)\n\(PlayerOptions.usage)")
}

let session: LibretroSession
do {
    session = try LibretroSession(options: options, disk: disk, unpacker: GameArchiveUnpackerImpl())
} catch {
    LaunchFailureNotice(app: .shared).show(title: options.title, reason: error.localizedDescription)
    fail(error.localizedDescription)
}

let app = NSApplication.shared
let delegate: PlayerAppDelegate
do {
    delegate = PlayerAppDelegate(
        player: GamePlayer(
            session: session,
            options: options,
            settings: PlayerSettingsImpl(console: options.console, defaults: .standard),
            states: StateKeeper(
                session: session, store: SaveStateStore(files: options.stateFiles, disk: disk), resumes: options.resumes
            ),
            view: GameView(renderer: try MetalRenderer(), notifications: .default),
            audio: AudioOutput(notifications: .default),
            gamepads: GamepadInput(),
            guns: options.usesGuns ? GunInput(layouts: options.gunLayouts) : nil,
            makeCommands: { onCommand in
                PlayerCommandReceiver(
                    pid: ProcessInfo.processInfo.processIdentifier, center: .default(), onCommand: onCommand
                )
            }
        ),
        title: options.title,
        windowed: options.windowed,
        app: app,
        notifications: .default
    )
} catch {
    fail(error.localizedDescription)
}
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
