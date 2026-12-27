import Foundation

/// RPCS3's pad profiles: reads the one a game would use, and writes one
/// with the players' own pads for a single launch (`--input-config`).
struct RPCS3PadProfiles {
    /// Name of the profile written for the players' pads, as RPCS3 lists it.
    static let profileName = "Mamer Pads"
    static let managedMarker = "# Managed by Mamer (pad layouts). Rewritten on every launch that uses them."

    private let dataDirectory: RPCS3DataDirectory
    private let fileSystem: FileSystem
    private let reader: EmulatorConfigFileReader

    init(dataDirectory: RPCS3DataDirectory, fileSystem: FileSystem = DefaultFileSystem()) {
        self.dataDirectory = dataDirectory
        self.fileSystem = fileSystem
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    /// RPCS3 writes title IDs without the dash ("BCES01070").
    static func titleID(serial: String?) -> String? {
        serial.map { $0.uppercased().replacingOccurrences(of: "-", with: "") }
    }

    private var folder: URL {
        dataDirectory.root.appendingPathComponent("input_configs", isDirectory: true)
    }

    /// RPCS3 looks profiles up by name in this folder.
    func url(ofProfile name: String) -> URL {
        folder.appendingPathComponent("global/\(name).yml")
    }

    /// Writes the profile and returns the arguments that use it; empty
    /// when no player has a pad or it cannot be written, so the game
    /// starts with the user's own setup.
    func installForLaunch(serial: String?, players: [PlayerPad]) -> [String] {
        guard !players.isEmpty else { return [] }
        let text = Self.applying(players, to: userProfile(titleID: Self.titleID(serial: serial)))
        let url = url(ofProfile: Self.profileName)
        do {
            try fileSystem.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileSystem.writeData(Data((Self.managedMarker + "\n" + text).utf8), to: url, options: .atomic)
        } catch {
            NSLog("Mamer RPCS3: failed to write pad layouts: %@", error.localizedDescription)
            return []
        }
        return ["--input-config", Self.profileName]
    }

    /// The user's pad profile for the game, else the active global one.
    func userProfile(titleID: String?) -> String {
        if let titleID, let own = reader.read(folder.appendingPathComponent("\(titleID)/Default.yml")).text {
            return own
        }
        let active = reader.read(folder.appendingPathComponent("active_input_configurations.yml")).text
            .flatMap(Self.activeGlobalProfile) ?? "Default"
        return reader.read(url(ofProfile: active)).text ?? ""
    }

    /// The `global:` entry of active_input_configurations.yml.
    static func activeGlobalProfile(in text: String) -> String? {
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("global:") else { continue }
            let name = trimmed.dropFirst("global:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return name.isEmpty ? nil : name
        }
        return nil
    }

    // MARK: - File contents

    /// `profile` with each player's slot replaced; other slots stay.
    static func applying(_ players: [PlayerPad], to profile: String) -> String {
        players.reduce(profile) { text, player in
            YAMLSectionEditor.replacingSection("Player \(player.player) Input", body: body(for: player), in: text)
        }
    }

    /// Every pad goes through RPCS3's SDL handler, whose names are the
    /// same for every maker.
    static func body(for player: PlayerPad) -> [String] {
        let name = "\(player.pad.name) \(player.nameOrdinal)"
            .replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let bindings = inputNames.map { input, key in
            (key, player.controls(for: input).compactMap { controlNames[$0] }.joined(separator: ","))
        }
        return ["  Handler: SDL", "  Device: \"\(name)\"", "  Config:"]
            + (bindings + [("PS Button", "Guide")]).sorted { $0.0 < $1.0 }.map { "    \($0.0): \"\($0.1)\"" }
            + ["  Buddy Device: \"Null\""]
    }

    /// RPCS3's setting per `ConsoleInput` id.
    static let inputNames: [String: String] = [
        "dpad_up": "Up", "dpad_down": "Down", "dpad_left": "Left", "dpad_right": "Right",
        "button_cross": "Cross", "button_circle": "Circle", "button_square": "Square", "button_triangle": "Triangle",
        "shoulder_left": "L1", "shoulder_right": "R1", "trigger_left": "L2", "trigger_right": "R2",
        "button_select": "Select", "button_start": "Start",
        "stick_left.up": "Left Stick Up", "stick_left.down": "Left Stick Down",
        "stick_left.left": "Left Stick Left", "stick_left.right": "Left Stick Right", "stick_left.press": "L3",
        "stick_right.up": "Right Stick Up", "stick_right.down": "Right Stick Down",
        "stick_right.left": "Right Stick Left", "stick_right.right": "Right Stick Right", "stick_right.press": "R3",
    ]

    /// Names in RPCS3's SDL pad handler (sdl_pad_handler.cpp).
    static let controlNames: [PadControl: String] = [
        .south: "South", .east: "East", .west: "West", .north: "North",
        .leftShoulder: "LB", .rightShoulder: "RB", .leftTrigger: "LT", .rightTrigger: "RT",
        .leftStickPress: "LS", .rightStickPress: "RS", .select: "Back", .start: "Start",
        .dpadUp: "Up", .dpadDown: "Down", .dpadLeft: "Left", .dpadRight: "Right",
        .leftStickUp: "LS Y+", .leftStickDown: "LS Y-", .leftStickLeft: "LS X-", .leftStickRight: "LS X+",
        .rightStickUp: "RS Y+", .rightStickDown: "RS Y-", .rightStickLeft: "RS X-", .rightStickRight: "RS X+",
    ]
}
