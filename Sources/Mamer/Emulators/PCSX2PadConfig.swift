import Foundation

/// PCSX2 knows pads only by number, and SDL numbers them in the order it
/// finds them, which changes from launch to launch. SDL's own PlayStation
/// drivers find pads at once, though, while the same pads without their
/// driver turn up a moment later through Apple's framework. Leaving the
/// driver to one player's kind of pad therefore fixes who comes first.
///
/// Two pads of one kind still come in either order; nothing PCSX2 offers
/// tells them apart.
///
/// Wheels, joysticks and Wii Remotes also turn up at once, so a player's wheel takes the
/// place of the early kind: every gamepad is made to wait.
struct PCSX2PadOrder: Equatable {
    /// The players with the number each pad will get.
    let players: [PlayerPad]
    /// SDL hints for the launch environment.
    let hints: [String: String]

    private static let driverHints: [PadFamily: String] = [
        .dualShock4: "SDL_JOYSTICK_HIDAPI_PS4", .dualSense: "SDL_JOYSTICK_HIDAPI_PS5",
    ]

    init(players: [PlayerPad]) {
        let wheels = players.filter { !$0.pad.isGamepad || $0.pad.isWiiRemote }
        guard wheels.isEmpty else {
            let arrival = wheels.sorted { $0.index < $1.index }
                + players.filter { $0.pad.isGamepad && !$0.pad.isWiiRemote }.sorted { $0.index < $1.index }
            self.players = Self.number(players, by: arrival)
            hints = Self.driverHints.reduce(into: [:]) { $0[$1.value] = "0" }
            return
        }
        let early = players.map(\.pad.reference.family).first { Self.driverHints[$0] != nil }
        guard let early else {
            self.players = players
            hints = [:]
            return
        }
        // Stable: pads of one kind keep the order they were listed in.
        let arrival = players.filter { $0.pad.reference.family == early }.sorted { $0.index < $1.index }
            + players.filter { $0.pad.reference.family != early }.sorted { $0.index < $1.index }
        self.players = Self.number(players, by: arrival)
        hints = Self.driverHints.filter { $0.key != early }.reduce(into: [:]) { $0[$1.value] = "0" }
    }

    private static func number(_ players: [PlayerPad], by arrival: [PlayerPad]) -> [PlayerPad] {
        players.map { player in
            var numbered = player
            numbered.index = arrival.firstIndex { $0.player == player.player } ?? player.index
            return numbered
        }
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
        padTypes: ["DualShock2"],
        joystickPrefix: "Joy"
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
    func installForLaunch(
        serial: String?, players: [PlayerPad], multitap: MultitapState = .usersOwn
    ) -> [String] {
        guard !players.isEmpty,
              let settings = reader.read(root.appendingPathComponent("inis/PCSX2.ini")).text else { return [] }
        do {
            try write(Self.profile(players: players, globalSettings: settings, multitap: multitap), to: profileURL)
            // PCSX2 reads multitaps with the game's settings, not the profile.
            let game = [EmulatorSetting(section: "EmuCore", key: "InputProfileName", value: Self.profileName)]
                + Self.multitapSettings(multitap, players: players)
            try write(game.reduce(gameSettings(serial: serial)) { $1.applied(to: $0) }, to: gameConfigURL)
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
    /// that do not change (light guns included) are copied over. A wheel
    /// takes the place of the player's gun; the pad playing it goes quiet
    /// as a DualShock, or every pedal would also press L2 or R2.
    static func profile(
        players: [PlayerPad], globalSettings: String, multitap: MultitapState = .usersOwn
    ) -> String {
        let kept = ["Pad"] + (1...8).map { "Pad\($0)" } + (1...2).map { "USB\($0)" }
        let profile = kept.reduce("") { text, name in
            let base = INISectionEditor.body(ofSection: name, in: globalSettings)
            var body = base
            if let player = players.first(where: { PlayStationMultitap.pad(forPlayer: $0.player, multitap).map { "Pad\($0)" } == name }) {
                let quiet = PCSX2Wheel.wheel(forController: player.controllerKey) == nil ? player : player.silenced
                body = section.body(for: quiet, device: "SDL-\(player.index)", base: base ?? [])
            } else if let player = players.first(where: { name == "USB\($0.player)" }),
                      let wheel = PCSX2Wheel.wheel(forController: player.controllerKey) {
                body = wheel.body(for: player, device: "SDL-\(player.index)")
            }
            guard let body else { return text }
            return INISectionEditor.replacingSection(name, body: body, in: text)
        }
        return multitapSettings(multitap, players: players).reduce(profile) { $1.applied(to: $0) }
    }

    /// Empty to keep the user's own.
    private static func multitapSettings(_ state: MultitapState, players: [PlayerPad]) -> [EmulatorSetting] {
        guard state != .usersOwn else { return [] }
        let isPlugged = state == .plugged
        return [isPlugged, isPlugged && PlayStationMultitap.needsSecond(players)].enumerated().map {
            EmulatorSetting(section: "Pad", key: "MultitapPort\($0 + 1)", value: "\($1)")
        }
    }
}
