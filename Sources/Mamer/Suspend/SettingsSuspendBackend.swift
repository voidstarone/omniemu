import AppKit

/// Asks an emulator to quit the way it handles cleanly.
@MainActor
protocol EmulatorQuitting {
    func quit(pid: Int32, by method: EmulatorQuitMethod)
}

enum EmulatorQuitMethod: Sendable {
    case terminateSignal
    /// The Quit menu command, for apps that simply die on a signal.
    case quitCommand
}

struct EmulatorQuitterImpl: EmulatorQuitting {
    func quit(pid: Int32, by method: EmulatorQuitMethod) {
        guard pid > 0 else { return }
        switch method {
        case .terminateSignal: kill(pid, SIGTERM)
        case .quitCommand: NSRunningApplication(processIdentifier: pid)?.terminate()
        }
    }
}

/// An emulator that writes a separate "resume" state when it quits, if its
/// settings say so. That file is not one of the user's numbered slots.
struct ResumeStateFormat: Sendable {
    /// The settings file, below Application Support.
    let settingsFile: String
    let settings: @Sendable (_ isResuming: Bool) -> [EmulatorSetting]
    let quitMethod: EmulatorQuitMethod
    let resumeArguments: @Sendable (URL) -> [String]
    /// The state folder as the settings text names it.
    let stateDirectory: @Sendable (_ settings: String) -> String
    let isState: @Sendable (_ fileName: String, GameDefinition) -> Bool
    /// The file, below Application Support, that may say a game's core has
    /// no save states, with the line saying so.
    var coreInfo: @Sendable (GameDefinition) -> String? = { _ in nil }

    static let all: [String: ResumeStateFormat] = [
        BackendID.duckStation: duckStation,
        BackendID.pcsx2: pcsx2,
        BackendID.retroArch: retroArch,
    ]

    /// Its confirmation dialog would wait behind the overlay.
    private static let duckStation = ResumeStateFormat(
        settingsFile: "DuckStation/settings.ini",
        settings: { _ in [
            EmulatorSetting(section: "Main", key: "SaveStateOnExit", value: "true"),
            EmulatorSetting(section: "Main", key: "ConfirmPowerOff", value: "false"),
        ] },
        quitMethod: .terminateSignal,
        resumeArguments: { ["-statefile", $0.path] },
        stateDirectory: { folder("SaveStates", in: $0) ?? "savestates" },
        isState: { name, _ in name.hasSuffix("_resume.sav") }
    )

    /// PCSX2 skips its confirmation for a quit signal.
    private static let pcsx2 = ResumeStateFormat(
        settingsFile: "PCSX2/inis/PCSX2.ini",
        settings: { _ in [EmulatorSetting(section: "EmuCore", key: "SaveStateOnShutdown", value: "true")] },
        quitMethod: .terminateSignal,
        resumeArguments: { ["-statefile", $0.path] },
        stateDirectory: { folder("Savestates", in: $0) ?? "sstates" },
        isState: { name, _ in name.hasSuffix(".resume.p2s") }
    )

    /// RetroArch finds its automatic state by itself, so continuing is a
    /// setting instead of an argument.
    private static let retroArch = ResumeStateFormat(
        settingsFile: "RetroArch/config/retroarch.cfg",
        settings: { isResuming in
            [EmulatorSetting(key: "savestate_auto_save", value: "\"true\"")]
                + (isResuming ? [EmulatorSetting(key: "savestate_auto_load", value: "\"true\"")] : [])
        },
        quitMethod: .quitCommand,
        resumeArguments: { _ in [] },
        stateDirectory: { text in
            let value = EmulatorSetting(key: "savestate_directory").currentValue(in: text) ?? ""
            return value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        },
        isState: { name, game in
            name == game.mediaURL.deletingPathExtension().lastPathComponent + ".state.auto"
        },
        coreInfo: { game in
            game.launchHints["core"].map {
                let core = URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent
                return "RetroArch/info/\(core).info"
            }
        }
    )

    private static func folder(_ key: String, in settings: String) -> String? {
        EmulatorSetting(section: "Folders", key: key).currentValue(in: settings)
    }
}

/// Suspends through a `ResumeStateFormat`: switches the emulator's own
/// save-on-exit on for the length of the game, then quits it normally.
@MainActor
final class SettingsSuspendBackendImpl: GameSuspendBackend {
    private let format: ResumeStateFormat
    private let temporarySettings: TemporaryEmulatorSettings
    private let support: URL
    private let fs: FileSystem
    private let finder: SavedStateFinding
    private let quitter: EmulatorQuitting
    /// Whether the running emulator was started with the settings it needs.
    private var isPrepared = false

    init(
        format: ResumeStateFormat,
        temporarySettings: TemporaryEmulatorSettings,
        support: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Application Support", isDirectory: true),
        fs: FileSystem = DefaultFileSystem(),
        finder: SavedStateFinding = SavedStateFinderImpl(),
        quitter: EmulatorQuitting = EmulatorQuitterImpl()
    ) {
        self.format = format
        self.temporarySettings = temporarySettings
        self.support = support
        self.fs = fs
        self.finder = finder
        self.quitter = quitter
    }

    private var settingsFile: URL { support.appendingPathComponent(format.settingsFile) }

    func prepareForLaunch(of game: GameDefinition, resuming state: URL?) -> [String] {
        isPrepared = temporarySettings.apply(format.settings(state != nil), to: settingsFile)
        return state.map(format.resumeArguments) ?? []
    }

    func launchEnded() {
        isPrepared = false
        temporarySettings.restore()
    }

    func canSuspend(_ game: GameDefinition) -> Bool {
        guard isPrepared else { return false }
        guard let info = format.coreInfo(game),
              let text = EmulatorConfigFileReader(fileSystem: fs).read(support.appendingPathComponent(info)).text
        else { return true }
        return EmulatorSetting(key: "savestate").currentValue(in: text) != "\"false\""
    }

    func requestSuspend(_ game: GameDefinition, pid: Int32) {
        quitter.quit(pid: pid, by: format.quitMethod)
    }

    /// A quit request cannot be taken back.
    func cancelRequest() {}

    func savedState(of game: GameDefinition, since date: Date) -> URL? {
        let settings = EmulatorConfigFileReader(fileSystem: fs).read(settingsFile).text ?? ""
        let path = (format.stateDirectory(settings) as NSString).expandingTildeInPath
        // RetroArch without a state folder saves beside the game.
        let directory = path.isEmpty || path == "default"
            ? game.mediaURL.deletingLastPathComponent()
            : URL(fileURLWithPath: path, isDirectory: true, relativeTo: emulatorFolder)
        return finder.newestFile(in: directory.absoluteURL, since: date) { format.isState($0, game) }
    }

    /// "DuckStation" in "DuckStation/settings.ini": relative folders in the
    /// settings start there.
    private var emulatorFolder: URL {
        let name = format.settingsFile.split(separator: "/").first.map(String.init) ?? ""
        return support.appendingPathComponent(name, isDirectory: true)
    }
}
