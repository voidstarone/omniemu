import Foundation

/// Gives Dolphin the players' pads for one launch. Dolphin takes input
/// profiles per game from the game's settings files, of which it reads
/// `<id>r<revision>.ini` last. Users and Dolphin itself write `<id>.ini`,
/// so the revision's file is normally Mamer's alone; lines added to an
/// existing one are taken out again.
struct DolphinPadConfigWriter {
    static let beginMarker = "# Mamer pad layouts: begin. Removed when the game ends."
    static let endMarker = "# Mamer pad layouts: end"

    /// Dolphin's user folder.
    private let root: URL
    private let fileSystem: FileSystem
    private let discReader: NintendoDiscReading
    private let reader: EmulatorConfigFileReader

    init(
        root: URL,
        fileSystem: FileSystem = DefaultFileSystem(),
        discReader: NintendoDiscReading = NintendoDiscReaderImpl()
    ) {
        self.root = root
        self.fileSystem = fileSystem
        self.discReader = discReader
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    /// The folder named on Dolphin's command line, else the usual one.
    static func userDirectory(arguments: [String], home: URL = EmulatorDetector.defaultHome()) -> URL {
        for (index, argument) in arguments.enumerated() {
            if ["-u", "--user"].contains(argument), index + 1 < arguments.count {
                return URL(fileURLWithPath: (arguments[index + 1] as NSString).expandingTildeInPath, isDirectory: true)
            }
            if argument.hasPrefix("--user=") {
                let path = String(argument.dropFirst("--user=".count))
                return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            }
        }
        return home.appendingPathComponent("Library/Application Support/Dolphin", isDirectory: true)
    }

    static func profileName(player: Int) -> String { "Mamer Player \(player)" }

    private var gameSettingsFolder: URL { root.appendingPathComponent("GameSettings", isDirectory: true) }

    func profileURL(port: DolphinController.Port, player: Int) -> URL {
        root.appendingPathComponent("Config/Profiles/\(port.profileFolder)/\(Self.profileName(player: player)).ini")
    }

    // MARK: - Launch

    /// Writes the players' profiles and points the game at them. Without
    /// players, or when anything fails, the game starts with the user's
    /// own setup.
    /// - Parameter realRemotes: players with a real Wii Remote. Dolphin
    ///   finds those itself, twice a second on macOS, where it reads only
    ///   remotes the system has connected: its scanning setting, which is
    ///   for Bluetooth searches, has no part in it (WiimoteReal.cpp,
    ///   IOhidapi.cpp).
    func installForLaunch(of game: GameDefinition, players: [PlayerPad], realRemotes: [Int] = []) {
        removeInstalled()
        let seats = players.compactMap(Self.seat) + realRemotes.map(Self.seat(realRemoteOf:))
        guard !seats.isEmpty else { return }
        guard let name = discReader.disc(at: game.mediaURL)?.settingsName else {
            NSLog("Mamer Dolphin: no game id in %@; pad layouts not applied", game.mediaURL.lastPathComponent)
            return
        }
        let gameFile = gameSettingsFolder.appendingPathComponent("\(name).ini")
        let existing = reader.read(gameFile)
        guard existing == .missing || existing.text != nil else {
            NSLog("Mamer Dolphin: cannot read %@; pad layouts not applied", gameFile.path)
            return
        }
        do {
            for seat in seats {
                let settings = root.appendingPathComponent("Config/\(seat.port.settingsFile)")
                try write(seat.profile(reader.read(settings).text ?? ""), to: profileURL(port: seat.port, player: seat.player))
            }
            let controls = seats.sorted { $0.player < $1.player }.flatMap {
                Self.gameControls(player: $0.player, port: $0.port, plug: $0.plug, consoleKey: game.consoleKey)
            }
            try write(Self.adding(controls, to: existing.text ?? ""), to: gameFile)
        } catch {
            NSLog("Mamer Dolphin: failed to write pad layouts: %@", error.localizedDescription)
            removeInstalled()
        }
    }

    /// What one player gets.
    private struct Seat {
        let player: Int
        let port: DolphinController.Port
        /// What goes into the port.
        let plug: String
        /// The profile file, given the user's own settings.
        let profile: (String) -> String
    }

    private static func seat(_ player: PlayerPad) -> Seat? {
        DolphinController.all[player.controllerKey].map { controller in
            Seat(player: player.player, port: controller.port, plug: controller.port.pluggedIn) {
                profile(for: player, controller: controller, userSettings: $0)
            }
        }
    }

    private static func seat(realRemoteOf player: Int) -> Seat {
        Seat(player: player, port: .wiiRemote, plug: DolphinController.Port.realRemote) {
            realRemoteProfile(player: player, userSettings: $0)
        }
    }

    /// Takes back everything `installForLaunch` wrote, also what a launch
    /// left behind that Mamer did not see end.
    func removeInstalled() {
        let files = (try? fileSystem.contentsOfDirectory(at: gameSettingsFolder, includingPropertiesForKeys: nil, options: [])) ?? []
        for file in files where file.pathExtension == "ini" {
            guard let text = reader.read(file).text else { continue }
            let own = Self.removingControls(from: text)
            guard own != text else { continue }
            do {
                if own.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try fileSystem.removeItem(at: file)
                } else {
                    try write(own, to: file)
                }
            } catch {
                NSLog("Mamer Dolphin: failed to restore %@: %@", file.path, error.localizedDescription)
                // It still names the profiles, which must stay then.
                return
            }
        }
        for port in DolphinController.Port.allCases {
            for player in 1...PadEmulator.dolphin.playerCount {
                let url = profileURL(port: port, player: player)
                if fileSystem.fileExists(atPath: url.path) { try? fileSystem.removeItem(at: url) }
            }
        }
    }

    private func write(_ text: String, to url: URL) throws {
        try fileSystem.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileSystem.writeData(Data(text.utf8), to: url, options: .atomic)
    }

    // MARK: - Game settings

    /// Lines of the `[Controls]` section that plug a player's controller in
    /// and, on the Wii, unplug the other kind: the same pad must not work
    /// two controllers.
    static func gameControls(player: Int, port: DolphinController.Port, plug: String, consoleKey: String) -> [String] {
        let others = consoleKey == DolphinProvider.wii.key ? DolphinController.Port.allCases.filter { $0 != port } : []
        return [
            "\(port.profileKey(player: player)) = \(profileName(player: player))",
            "\(port.plugKey(player: player)) = \(plug)",
        ] + others.map { "\($0.plugKey(player: player)) = \(DolphinController.Port.unplugged)" }
    }

    /// Appended as a section of its own: Dolphin merges sections of one
    /// name, and the last value counts.
    static func adding(_ controls: [String], to text: String) -> String {
        let separator = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
        return text + separator + (["[Controls]", beginMarker] + controls + [endMarker]).joined(separator: "\n") + "\n"
    }

    static func removingControls(from text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let begin = lines.firstIndex(of: beginMarker) {
            let end = lines[begin...].firstIndex(of: endMarker) ?? lines.count - 1
            let hasHeader = begin > 0 && lines[begin - 1] == "[Controls]"
            lines.removeSubrange((hasHeader ? begin - 1 : begin)...end)
        }
        return removingRewrittenControls(from: lines).joined(separator: "\n")
    }

    /// Dolphin drops comments, and so the markers, when the user changes
    /// the game's properties while it runs. The profiles' names still tell
    /// which players' lines are Mamer's.
    private static func removingRewrittenControls(from lines: [String]) -> [String] {
        let ports = DolphinController.Port.allCases
        let players = (1...PadEmulator.dolphin.playerCount).filter { player in
            ports.contains { lines.contains("\($0.profileKey(player: player)) = \(profileName(player: player))") }
        }
        guard !players.isEmpty else { return lines }
        let keys = Set(players.flatMap { player in
            ports.flatMap { [$0.profileKey(player: player), $0.plugKey(player: player)] }
        })
        var kept = lines.filter { line in
            !keys.contains(line.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces))
        }
        if let header = kept.firstIndex(of: "[Controls]"),
           kept[(header + 1)...].first.map({ $0.isEmpty || $0.hasPrefix("[") }) ?? true {
            kept.remove(at: header)
        }
        return kept
    }

    // MARK: - Profiles

    /// Dolphin's name for a pad: backend, number, name. The number only
    /// counts pads of the same name, so it is stable unless a player has
    /// one of several identical pads.
    static func deviceName(_ player: PlayerPad) -> String {
        "SDL/\(player.nameOrdinal - 1)/\(player.pad.name)"
    }

    /// The profile file for a player.
    ///
    /// After loading a game's profile Dolphin looks for the remaining
    /// players' sections in that same file (InputConfig::LoadConfig), and
    /// clears those it does not find. So the profile comes with a copy of
    /// the user's settings.
    static func profile(for player: PlayerPad, controller: DolphinController, userSettings: String) -> String {
        let section = controller.port.settingsSection(player: player.player)
        let own = INISectionEditor.body(ofSection: section, in: userSettings) ?? []
        return INISectionEditor.replacingSection(
            "Profile", body: body(for: player, controller: controller, own: own), in: userSettings
        )
    }

    /// A real remote needs no profile, but the profile's name is how its
    /// lines are found again when Dolphin has rewritten the game's file. It
    /// changes nothing in the user's settings.
    static func realRemoteProfile(player: Int, userSettings: String) -> String {
        let section = DolphinController.Port.wiiRemote.settingsSection(player: player)
        let own = INISectionEditor.body(ofSection: section, in: userSettings) ?? []
        return INISectionEditor.replacingSection(
            "Profile", body: own.filter { split($0)?.key != DolphinController.Port.sourceKey }, in: userSettings
        )
    }

    /// - Parameter own: the player's section of the user's settings. What
    ///   it sets beyond inputs that can be rebound (dead zones, a gyroscope)
    ///   is kept when it is for the same kind of pad; it would mean
    ///   nothing on another.
    private static func body(for player: PlayerPad, controller: DolphinController, own: [String]) -> [String] {
        let device = deviceName(player)
        let settings = own.compactMap(split)
        let isSamePad = settings.contains { $0.key == "Device" && isSameKind($0.value, device) }
        // Buttons of the port's other controllers go too: with a Classic
        // Controller plugged in, the remote holding it still works.
        let inputNames = DolphinController.all.values.filter { $0.port == controller.port }.flatMap { $0.inputNames.values.joined() }
        // A profile's source would count over the game's.
        let replaced = Set(inputNames).union(controller.fixedSettings.keys).union(["Device", DolphinController.Port.sourceKey])
        let kept = isSamePad ? settings.filter { !replaced.contains($0.key) } : []
        let defaults = controller.defaultSettings.merging(["Rumble/Motor": "`Motor`"]) { own, _ in own }
            .filter { setting in !kept.contains { $0.key == setting.key } }
        let bindings = controller.inputNames.flatMap { input, names -> [(key: String, value: String)] in
            let controls = player.controls(for: input).map { "`\(name(of: $0))`" }.joined(separator: " | ")
            return controls.isEmpty ? [] : names.map { ($0, controls) }
        }
        let added = (controller.fixedSettings.map { ($0.key, $0.value) } + defaults.map { ($0.key, $0.value) } + bindings)
            .sorted { $0.0 < $1.0 }
        return ["Device = \(device)"] + kept.map { "\($0.key) = \($0.value)" } + added.map { "\($0.0) = \($0.1)" }
    }

    /// Whether two device names differ in nothing but the number.
    private static func isSameKind(_ one: String, _ other: String) -> Bool {
        func parts(_ device: String) -> [Substring] { device.split(separator: "/", maxSplits: 2) }
        let one = parts(one), other = parts(other)
        return one.count == 3 && other.count == 3 && one[0] == other[0] && one[2] == other[2]
    }

    private static func split(_ line: String) -> (key: String, value: String)? {
        guard let equals = line.firstIndex(of: "=") else { return nil }
        return (
            line[..<equals].trimmingCharacters(in: .whitespaces),
            line[line.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// Names of gamepad controls in Dolphin's SDL backend (SDLGamepad.h).
    /// It turns the sticks' vertical axes round: Y+ is up.
    private static func name(of control: PadControl) -> String {
        switch control {
        case .south: return "Button S"
        case .east: return "Button E"
        case .west: return "Button W"
        case .north: return "Button N"
        case .leftShoulder: return "Shoulder L"
        case .rightShoulder: return "Shoulder R"
        case .leftTrigger: return "Trigger L"
        case .rightTrigger: return "Trigger R"
        case .leftStickPress: return "Thumb L"
        case .rightStickPress: return "Thumb R"
        case .select: return "Back"
        case .start: return "Start"
        case .dpadUp: return "Pad N"
        case .dpadDown: return "Pad S"
        case .dpadLeft: return "Pad W"
        case .dpadRight: return "Pad E"
        case .leftStickUp: return "Left Y+"
        case .leftStickDown: return "Left Y-"
        case .leftStickLeft: return "Left X-"
        case .leftStickRight: return "Left X+"
        case .rightStickUp: return "Right Y+"
        case .rightStickDown: return "Right Y-"
        case .rightStickLeft: return "Right X-"
        case .rightStickRight: return "Right X+"
        }
    }
}
