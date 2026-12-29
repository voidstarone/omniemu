import Foundation

/// Gives MAME launches the Lua that saves, quits and continues.
@MainActor
protocol MAMESuspendScripting: AnyObject {
    /// Nil when this launch was not prepared for it.
    var script: String? { get }
}

/// MAME has no "save and quit" signal, so an autoboot script watches for a
/// trigger file. The state gets a name of its own per game, apart from the
/// slots the user saves to.
@MainActor
final class MAMESuspendBackendImpl: GameSuspendBackend, MAMESuspendScripting {
    static let directoryName = "OmniEmuSuspend"

    var executable: URL
    private let fs: FileSystem & TemporaryDirectoryProviding
    private let finder: SavedStateFinding
    private(set) var script: String?

    init(
        executable: URL,
        fs: FileSystem & TemporaryDirectoryProviding,
        finder: SavedStateFinding
    ) {
        self.executable = executable
        self.fs = fs
        self.finder = finder
    }

    private var directory: URL {
        fs.temporaryDirectory.appendingPathComponent(Self.directoryName, isDirectory: true)
    }
    /// Created by OmniEmu to ask for the save.
    private var trigger: URL { directory.appendingPathComponent("save-and-quit") }
    /// Created by the script once it runs in a machine that can be saved.
    private var ready: URL { directory.appendingPathComponent("ready") }

    static func stateName(for game: GameDefinition) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        return "omniemu-" + String(game.shortName.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }

    func prepareForLaunch(of game: GameDefinition, resuming state: URL?) -> [String] {
        script = nil
        do {
            try fs.createDirectory(at: directory, withIntermediateDirectories: true)
            for file in [trigger, ready] where fs.fileExists(atPath: file.path) {
                try fs.removeItem(at: file)
            }
            script = Self.script(
                stateName: Self.stateName(for: game),
                resuming: state?.deletingPathExtension().lastPathComponent,
                trigger: trigger.path,
                ready: ready.path
            )
        } catch {
            NSLog("OmniEmu: MAME games cannot be suspended: %@", error.localizedDescription)
        }
        return []
    }

    func launchEnded() {
        script = nil
        cancelRequest()
        try? fs.removeItem(at: ready)
    }

    func canSuspend(_ game: GameDefinition) -> Bool {
        fs.fileExists(atPath: ready.path)
    }

    func requestSuspend(_ game: GameDefinition, pid: Int32) {
        do {
            try fs.writeData(Data("save".utf8), to: trigger, options: .atomic)
        } catch {
            NSLog("OmniEmu: cannot ask MAME to save: %@", error.localizedDescription)
        }
    }

    func cancelRequest() {
        try? fs.removeItem(at: trigger)
    }

    func savedState(of game: GameDefinition, since date: Date) -> URL? {
        let name = Self.stateName(for: game) + ".sta"
        let directory = MAMESettingsFolder.url("state_directory", default: "sta", executable: executable, fs: fs)
        return finder.newestFile(in: directory, since: date) { $0 == name }
    }

    /// Drivers without reliable save states never report ready. The
    /// notifier lives in a global so Lua's collector cannot drop it.
    /// `resuming` names the state to load; it can be one saved when the app
    /// was called Mamer.
    static func script(stateName: String, resuming: String?, trigger: String, ready: String) -> String {
        """
        -- Written by OmniEmu: saves this game's place and quits when asked.
        do
          local machine = manager.machine
          if machine.system.supports_save then
            \(resuming.map { "machine:load(\(quoted($0)))" } ?? "-- fresh start")
            local next_check = 0
            omniemu_suspend_notifier = emu.add_machine_frame_notifier(function()
              local now = os.clock()
              if now < next_check then return end
              next_check = now + 0.05
              local request = io.open(\(quoted(trigger)), "r")
              if not request then return end
              request:close()
              omniemu_suspend_notifier:unsubscribe()
              machine:save(\(quoted(stateName)))
              machine:exit()
            end)
            local ready = io.open(\(quoted(ready)), "w")
            if ready then ready:close() end
          end
        end

        """
    }

    private static func quoted(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

/// Folders named in `mame.ini`. MAME runs in its executable's folder, so
/// relative paths start there.
enum MAMESettingsFolder {
    static func url(_ option: String, default builtIn: String, executable: URL, fs: FileSystem) -> URL {
        let home = executable.deletingLastPathComponent()
        let settings = EmulatorConfigFileReader(fileSystem: fs).read(home.appendingPathComponent("mame.ini")).text ?? ""
        let value = settings.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix(option + " ") }?
            .dropFirst(option.count)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        let path = ((value ?? builtIn) as NSString).expandingTildeInPath
        return path.hasPrefix("/")
            ? URL(fileURLWithPath: path, isDirectory: true)
            : home.appendingPathComponent(path, isDirectory: true)
    }
}
