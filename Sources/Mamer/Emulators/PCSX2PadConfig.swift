import Foundation

/// PCSX2 knows pads only by number, and SDL numbers them in the order it
/// finds them, which changes from launch to launch. SDL's own PlayStation
/// drivers find pads at once, though, while the same pads without their
/// driver turn up a moment later through Apple's framework. Leaving the
/// driver to one player's kind of pad therefore fixes who comes first.
///
/// Two pads of one kind still come in either order; nothing PCSX2 offers
/// tells them apart.
struct PCSX2PadOrder: Equatable {
    /// The players with the number each pad will get.
    let players: [PlayerPad]
    /// SDL hints for the launch environment.
    let hints: [String: String]

    private static let driverHints: [PadFamily: String] = [
        .dualShock4: "SDL_JOYSTICK_HIDAPI_PS4", .dualSense: "SDL_JOYSTICK_HIDAPI_PS5",
    ]

    init(players: [PlayerPad]) {
        let early = players.map(\.pad.reference.family).first { Self.driverHints[$0] != nil }
        guard let early else {
            self.players = players
            hints = [:]
            return
        }
        // Stable: pads of one kind keep the order they were listed in.
        let arrival = players.filter { $0.pad.reference.family == early }.sorted { $0.index < $1.index }
            + players.filter { $0.pad.reference.family != early }.sorted { $0.index < $1.index }
        self.players = players.map { player in
            var numbered = player
            numbered.index = arrival.firstIndex { $0.player == player.player } ?? player.index
            return numbered
        }
        hints = Self.driverHints.filter { $0.key != early }.reduce(into: [:]) { $0[$1.value] = "0" }
    }
}

/// Gives PCSX2 the players' pads for one launch, without editing its
/// settings: an input profile holding the controllers, and a copy of the
/// game's settings naming that profile, passed with `-gamecfg`.
struct PCSX2PadConfigWriter {
    static let profileName = "Mamer"
    static let managedMarker = "; Managed by Mamer (pad layouts). Rewritten on every launch that uses them."

    static let section = SDLPadSection(
        inputNames: SDLPadSection.dualShockInputNames,
        faceNames: ["FaceSouth", "FaceEast", "FaceWest", "FaceNorth"],
        padTypes: ["DualShock2"]
    )

    /// PCSX2's data folder, the parent of `inis`.
    private let root: URL
    private let fileSystem: FileSystem
    private let reader: EmulatorConfigFileReader

    init(
        root: URL = PCSX2GunConfigWriter.defaultIniURL().deletingLastPathComponent().deletingLastPathComponent(),
        fileSystem: FileSystem = DefaultFileSystem()
    ) {
        self.root = root
        self.fileSystem = fileSystem
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    var profileURL: URL { root.appendingPathComponent("inputprofiles/\(Self.profileName).ini") }
    var gameConfigURL: URL { root.appendingPathComponent("inis/mamer_game.ini") }

    /// Writes both files and returns the arguments that use them; empty
    /// when no player has a pad or the files cannot be written, so the
    /// game starts with the user's own setup.
    func installForLaunch(serial: String?, players: [PlayerPad]) -> [String] {
        guard !players.isEmpty,
              let settings = reader.read(root.appendingPathComponent("inis/PCSX2.ini")).text else { return [] }
        do {
            try write(Self.profile(players: players, globalSettings: settings), to: profileURL)
            let game = EmulatorSetting(section: "EmuCore", key: "InputProfileName", value: Self.profileName)
            try write(game.applied(to: gameSettings(serial: serial)), to: gameConfigURL)
        } catch {
            NSLog("Mamer PCSX2: failed to write pad layouts: %@", error.localizedDescription)
            return []
        }
        return ["-gamecfg", gameConfigURL.path]
    }

    private func write(_ text: String, to url: URL) throws {
        try fileSystem.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileSystem.writeData(Data((Self.managedMarker + "\n" + text).utf8), to: url, options: .atomic)
    }

    /// The user's settings for the game (`<serial>_<checksum>.ini`), which
    /// `-gamecfg` would otherwise hide.
    private func gameSettings(serial: String?) -> String {
        guard let serial = serial?.uppercased(), !serial.isEmpty else { return "" }
        let folder = root.appendingPathComponent("gamesettings", isDirectory: true)
        let files = (try? fileSystem.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
        return files
            .filter { $0.lastPathComponent.uppercased().hasPrefix(serial + "_") && $0.pathExtension == "ini" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first.flatMap { reader.read($0).text } ?? ""
    }

    /// An input profile replaces every pad and USB binding, so the ones
    /// that do not change (light guns included) are copied over.
    static func profile(players: [PlayerPad], globalSettings: String) -> String {
        let kept = ["Pad"] + (1...8).map { "Pad\($0)" } + (1...2).map { "USB\($0)" }
        return kept.reduce("") { text, name in
            let base = INISectionEditor.body(ofSection: name, in: globalSettings)
            let player = players.first { name == "Pad\($0.player)" }
            guard let body = player.map({ section.body(for: $0, device: "SDL-\($0.index)", base: base ?? []) }) ?? base else {
                return text
            }
            return INISectionEditor.replacingSection(name, body: body, in: text)
        }
    }
}
