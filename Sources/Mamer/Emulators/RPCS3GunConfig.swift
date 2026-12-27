import Foundation

/// Sets RPCS3 up for the light guns, for one launch at a time.
///
/// RPCS3 on macOS has no per-device light gun (its GunCon 3 aims with the
/// system mouse), but its "Fake" PlayStation Move aims at the absolute
/// position of a pad's left stick, which is what the MamerGunHID sticks
/// carry. The PS3 gun games play with Move, so each gun becomes one.
///
/// Nothing of the user's is edited. RPCS3 takes both files this writes on
/// its command line, for that launch only:
/// - `--config`: the game's settings with Move and its camera turned on.
///   This replaces the per-game settings RPCS3 would load itself (the
///   user's custom ones, else RPCS3's recommended ones), so they are the
///   starting point here;
/// - `--input-config`: the user's pad profile with the guns added in the
///   two pad slots Move reads.
struct RPCS3GunConfigWriter {
    /// Name of the pad profile, as RPCS3 lists it.
    static let inputProfileName = "Mamer Light Guns"
    static let managedMarker = "# Managed by Mamer (light guns). Rewritten on every light-gun launch."

    private let dataDirectory: RPCS3DataDirectory
    private let fileSystem: FileSystem
    private let reader: EmulatorConfigFileReader

    init(dataDirectory: RPCS3DataDirectory, fileSystem: FileSystem = DefaultFileSystem()) {
        self.dataDirectory = dataDirectory
        self.fileSystem = fileSystem
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    /// Where the launch's game settings are written.
    var gameConfigURL: URL {
        dataDirectory.root.appendingPathComponent("custom_configs/mamer_light_guns.yml")
    }

    /// Where the launch's pad profile is written; RPCS3 looks profiles up
    /// by name in this folder.
    var inputProfileURL: URL {
        dataDirectory.root.appendingPathComponent("input_configs/global/\(Self.inputProfileName).yml")
    }

    /// Writes both files and returns the arguments that make RPCS3 use
    /// them; empty (logged) when they could not be written, so the game
    /// still starts with the user's own setup.
    func installForLaunch(serial: String?) -> [String] {
        // RPCS3 writes title IDs without the dash ("BCES01070").
        let titleID = serial.map { $0.uppercased().replacingOccurrences(of: "-", with: "") }
        do {
            try write(Self.gameConfig(base: gameSettings(titleID: titleID)), to: gameConfigURL)
            try write(Self.inputProfile(base: padProfile(titleID: titleID)), to: inputProfileURL)
        } catch {
            NSLog("Mamer RPCS3: failed to write light gun settings: %@", error.localizedDescription)
            return []
        }
        return ["--config", gameConfigURL.path, "--input-config", Self.inputProfileName]
    }

    private func write(_ text: String, to url: URL) throws {
        try fileSystem.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileSystem.writeData(Data((Self.managedMarker + "\n" + text).utf8), to: url, options: .atomic)
    }

    // MARK: - What the launch would have used

    /// The user's custom settings for the game, else RPCS3's recommended
    /// ones, else nothing (the global settings always apply underneath).
    private func gameSettings(titleID: String?) -> String {
        guard let titleID else { return "" }
        let custom = dataDirectory.root.appendingPathComponent("custom_configs/config_\(titleID).yml")
        return reader.read(custom).text ?? recommendedSettings(titleID: titleID) ?? ""
    }

    private struct RecommendedSettings: Decodable {
        struct Game: Decodable { let config: String? }
        let games: [String: Game]
    }

    private func recommendedSettings(titleID: String) -> String? {
        let url = dataDirectory.root.appendingPathComponent("GuiConfigs/config_database.dat")
        guard let data = try? fileSystem.readData(from: url),
              let database = try? JSONDecoder().decode(RecommendedSettings.self, from: data) else { return nil }
        return database.games[titleID]?.config
    }

    /// The user's pad profile for the game, else the active global one.
    private func padProfile(titleID: String?) -> String {
        let profiles = dataDirectory.root.appendingPathComponent("input_configs", isDirectory: true)
        if let titleID,
           let own = reader.read(profiles.appendingPathComponent("\(titleID)/Default.yml")).text {
            return own
        }
        let active = reader.read(profiles.appendingPathComponent("active_input_configurations.yml")).text
            .flatMap(Self.activeGlobalProfile) ?? "Default"
        return reader.read(profiles.appendingPathComponent("global/\(active).yml")).text ?? ""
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

    /// `base` with Move aimed by pads, and the PS Eye camera without which
    /// games refuse to use Move.
    static func gameConfig(base: String) -> String {
        YAMLSectionEditor.setting(
            [("Camera", "Fake"), ("Camera type", "PS Eye"), ("Move", "Fake")],
            inSection: "Input/Output",
            of: base
        )
    }

    /// `base` with each gun in the pad slot its Move reads.
    static func inputProfile(base: String) -> String {
        GunSDLIdentity.slots.reduce(base) { text, slot in
            YAMLSectionEditor.replacingSection(
                "Player \(moveControllerPlayer(slot: slot)) Input", body: padBody(slot: slot), in: text
            )
        }
    }

    /// RPCS3 hands Move controllers the pad slots from the last one down
    /// (`pad_num` in cellGem.cpp): Move 1 is player 7, Move 2 player 6.
    /// The user's own pads stay on player 1 up.
    static func moveControllerPlayer(slot: Int) -> Int { 8 - slot }

    /// One pad slot driven by a gun stick. The pad buttons are the ones
    /// RPCS3's default Move mapping (gem.yml) reads: R2 = T (trigger),
    /// R1 = the Move button.
    ///
    /// Aim has to reach the game unbent: no dead zones, and squircling off
    /// (RPCS3's default bends the corners).
    ///
    /// The magazine button shoots off screen: it pulls the trigger while
    /// pushing the stick fully left, which RPCS3 treats as aiming outside
    /// the screen. The gun's own aim would cancel that push, so the same
    /// button is also the "analog limiter", which scales the real stick by
    /// the multiplier (0) while held.
    static func padBody(slot: Int) -> [String] {
        let offscreen = GunPadButton.faceWest.rpcs3Name
        let bindings: [(String, String)] = [
            ("Left Stick Left", "LS X-,\(offscreen)"),
            ("Left Stick Right", "LS X+"),
            ("Left Stick Up", "LS Y+"),
            ("Left Stick Down", "LS Y-"),
            ("R2", "\(GunPadButton.faceSouth.rpcs3Name),\(offscreen)"),
            ("R1", GunPadButton.faceEast.rpcs3Name),
            ("Start", GunPadButton.faceNorth.rpcs3Name),
            ("Cross", GunPadButton.back.rpcs3Name),
            ("Select", GunPadButton.start.rpcs3Name),
            ("Circle", GunPadButton.leftShoulder.rpcs3Name),
            ("Up", GunPadButton.dpadUp.rpcs3Name),
            ("Down", GunPadButton.dpadDown.rpcs3Name),
            ("Left", GunPadButton.dpadLeft.rpcs3Name),
            ("Right", GunPadButton.dpadRight.rpcs3Name),
            ("Analog Limiter Button", offscreen),
        ]
        let numbers: [(String, Int)] = [
            ("Left Stick Multiplier", 0),
            ("Left Stick Deadzone", 0),
            ("Left Stick Anti-Deadzone", 0),
            ("Left Pad Squircling Factor", 0),
        ]
        return ["  Handler: SDL", "  Device: \"\(deviceName(slot: slot))\"", "  Config:"]
            + bindings.map { "    \($0.0): \"\($0.1)\"" }
            + numbers.map { "    \($0.0): \($0.1)" }
            + ["  Buddy Device: \"Null\""]
    }

    /// RPCS3 names SDL pads "<name> <n>", counting pads of the same name;
    /// every gun stick has its own name, so n is always 1.
    static func deviceName(slot: Int) -> String {
        "\(GunGamepadMapping.stickName(slot: slot)) 1"
    }
}

private extension GunPadButton {
    /// Input name in RPCS3's SDL pad handler.
    var rpcs3Name: String {
        switch self {
        case .faceSouth: return "South"
        case .faceEast: return "East"
        case .faceWest: return "West"
        case .faceNorth: return "North"
        case .back: return "Back"
        case .start: return "Start"
        case .leftShoulder: return "LB"
        case .dpadUp: return "Up"
        case .dpadDown: return "Down"
        case .dpadLeft: return "Left"
        case .dpadRight: return "Right"
        }
    }
}

/// Edits of one top-level block in the YAML RPCS3 writes: block style,
/// section names at column zero, two-space indents. Other lines are kept
/// as they are.
enum YAMLSectionEditor {
    /// `text` with the block `name:` replaced by `body` (lines carrying
    /// their own indent), appended when missing.
    static func replacingSection(_ name: String, body: [String], in text: String) -> String {
        var lines = splitLines(text)
        let block = ["\(name):"] + body
        if let range = sectionRange(name, in: lines) {
            lines.replaceSubrange(range, with: block)
        } else {
            lines += block
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// `text` with plain `key: value` entries set in the block `name:`;
    /// its other entries are kept.
    static func setting(_ values: [(key: String, value: String)], inSection name: String, of text: String) -> String {
        let lines = splitLines(text)
        var body = sectionRange(name, in: lines).map { Array(lines[$0].dropFirst()) } ?? []
        body.removeAll { line in values.contains { line.hasPrefix("  \($0.key):") } }
        return replacingSection(name, body: body + values.map { "  \($0.key): \($0.value)" }, in: text)
    }

    private static func splitLines(_ text: String) -> [String] {
        var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    private static func sectionRange(_ name: String, in lines: [String]) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { $0.hasPrefix("\(name):") }) else { return nil }
        let end = lines[(start + 1)...].firstIndex { !$0.isEmpty && !$0.hasPrefix(" ") } ?? lines.count
        return start..<end
    }
}
