import Foundation

/// The PlayStation light guns DuckStation emulates. Games support one, the
/// other or both, and ignore a gun they were not written for.
enum DuckStationGunType: Sendable {
    /// Namco GunCon (Time Crisis, Point Blank).
    case gunCon
    /// Konami Justifier (Lethal Enforcers, Die Hard Trilogy).
    case justifier

    /// The gun for a game supporting `controllers` (DuckStation's type
    /// names); GunCon wins when both work. Nil when the game takes neither.
    /// Games the database does not list (nil) get the common GunCon.
    init?(supportedControllers controllers: Set<String>?) {
        guard let controllers else {
            self = .gunCon
            return
        }
        if controllers.contains(Self.gunCon.typeName) {
            self = .gunCon
        } else if controllers.contains(Self.justifier.typeName) {
            self = .justifier
        } else {
            return nil
        }
    }

    /// DuckStation's controller `Type` name.
    var typeName: String {
        switch self {
        case .gunCon: return "GunCon"
        case .justifier: return "Justifier"
        }
    }

    /// The same gun in `ConsoleGunCatalog`.
    var key: String {
        switch self {
        case .gunCon: return ConsoleGunCatalog.gunConKey
        case .justifier: return ConsoleGunCatalog.playStationJustifierKey
        }
    }

    /// DuckStation's names for the gun's inputs, in the order they are
    /// written.
    var inputNames: [(name: String, input: String)] {
        switch self {
        case .gunCon:
            return [("Trigger", "trigger"), ("A", "button_a"), ("B", "button_b"), ("ShootOffscreen", "offscreen")]
        case .justifier:
            return [
                ("Trigger", "trigger"), ("Start", "button_start"), ("Back", "button_back"), ("ShootOffscreen", "offscreen"),
            ]
        }
    }
}

/// Writes DuckStation per-game controller settings: for light-gun games
/// both ports become the gun the game supports, bound to the OmniEmuGunHID
/// virtual sticks; otherwise the players' own pads (`DuckStationPadConfig`).
///
/// DuckStation's light guns have no absolute-pointer binding; the `Relative*`
/// half-axis bindings map an axis deflection straight to a screen fraction
/// (`(axis + 1) / 2` in `LightgunController::GetAbsolutePositionFromRelativeAxes`),
/// so an absolute stick axis IS an absolute aim position. The virtual sticks
/// carry the gun aim on axes 0/1 (0..4095), which SDL presents as signed
/// 16-bit values — no system cursor involved.
///
/// Files are marked with a comment line; the writer only overwrites or
/// deletes files it manages, so hand-made per-game settings DuckStation
/// itself wrote are never clobbered.
final class DuckStationGunConfigWriter: EmulatorGunConfigurator {
    /// Marker line of every file this type writes. It is written as the
    /// first line, but a file counts as managed (safe to replace or
    /// remove) when the marker appears anywhere in it: the check has
    /// always been containment, and narrowing it to the first line would
    /// change which files already on disk are recognised.
    /// How files written when the app was called Mamer are marked.
    static let oldManagedMarker = "# Managed by Mamer (DuckStation gun bindings) - do not edit."
    static let managedMarker = "# Managed by OmniEmu (DuckStation gun bindings) - do not edit."

    private let settingsDirectory: URL
    private let fileSystem: FileSystem
    private let reader: EmulatorConfigFileReader
    /// The gun a disc serial supports, or nil when it supports none.
    private let gunType: (String) -> DuckStationGunType?
    /// What the players' guns do as that gun, by slot.
    private let gunLayouts: (DuckStationGunType, GameDefinition) -> [Int: GunLayout]
    /// The players' own pads for a game.
    private let pads: (GameDefinition) -> [PlayerPad]
    /// What to do with the multitap when those players play a game.
    private let multitap: (GameDefinition, [PlayerPad]) -> MultitapState

    init(
        settingsDirectory: URL,
        fileSystem: FileSystem,
        gunType: @escaping (String) -> DuckStationGunType? = { _ in .gunCon },
        gunLayouts: @escaping (DuckStationGunType, GameDefinition) -> [Int: GunLayout] = { gun, _ in GunLayout.standards(gun.key) },
        pads: @escaping (GameDefinition) -> [PlayerPad] = { _ in [] },
        multitap: @escaping (GameDefinition, [PlayerPad]) -> MultitapState = { _, _ in .usersOwn }
    ) {
        self.pads = pads
        self.multitap = multitap
        self.gunType = gunType
        self.gunLayouts = gunLayouts
        self.settingsDirectory = settingsDirectory
        self.fileSystem = fileSystem
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    /// DuckStation reads per-game settings from `<serial>.ini` inside
    /// `~/Library/Application Support/DuckStation/gamesettings`.
    nonisolated static func defaultSettingsDirectory(
        home: URL
    ) -> URL {
        home
            .appendingPathComponent("Library/Application Support/DuckStation/gamesettings", isDirectory: true)
    }

    /// DuckStation reads `<serial>.ini` on boot, so the file is written
    /// (or removed) before every launch.
    func prepareForLaunch(of game: GameDefinition, lightGuns: Bool) {
        write(for: game, lightGuns: lightGuns)
    }

    /// Plugs the game's gun into both ports before a light-gun launch, or
    /// else the players' pads. With neither, the managed file is removed
    /// again, so the game falls back to the global controllers.
    func write(for game: GameDefinition, lightGuns: Bool) {
        guard let serial = game.serial?.uppercased(), !serial.isEmpty else {
            NSLog("OmniEmu DuckStation: no serial for %@, cannot write controller settings", game.title)
            return
        }
        let url = settingsDirectory.appendingPathComponent("\(serial).ini")

        let text: String
        if lightGuns, let gun = gunType(serial) {
            text = Self.iniText(gun: gun, layouts: gunLayouts(gun, game))
        } else if case let players = pads(game), !players.isEmpty {
            let global = reader.read(settingsDirectory.deletingLastPathComponent().appendingPathComponent("settings.ini"))
            text = Self.iniText(sections: DuckStationPadConfig.sections(
                players: players, globalSettings: global.text ?? "", multitap: multitap(game, players)
            ))
        } else {
            if isManaged(url) {
                try? fileSystem.removeItem(at: url)
            }
            return
        }

        if fileSystem.fileExists(atPath: url.path), !isManaged(url) {
            NSLog("OmniEmu DuckStation: %@ exists and is not OmniEmu-managed, leaving it alone", url.lastPathComponent)
            return
        }

        do {
            try fileSystem.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
            let data = Data(text.utf8)
            try fileSystem.writeData(data, to: url, options: .atomic)
        } catch {
            NSLog("OmniEmu DuckStation: failed to write controller settings %@: %@", url.path, error.localizedDescription)
        }
    }

    /// True when the file is readable UTF-8 text carrying the marker.
    /// Missing, unreadable and undecodable files are all "not managed":
    /// they are never replaced or removed.
    private func isManaged(_ url: URL) -> Bool {
        guard let text = reader.read(url).text else { return false }
        return [Self.managedMarker, Self.oldManagedMarker].contains(where: text.contains)
    }

    /// Controller ports DuckStation exposes; pad N is played by gun slot N.
    nonisolated static let ports = 1...2

    /// One `[PadN]` section: the gun bound to a slot's virtual stick by its
    /// SDL GUID, raw buttons and raw axes. Stick X/Y are absolute, so the
    /// half-axis bindings track 1:1.
    nonisolated static func padSection(slot: Int, gun: DuckStationGunType, layout: GunLayout) -> [String] {
        let device = "SDL-\(GunSDLIdentity.stickGuid(slot: slot))"
        return ["[Pad\(slot)]", "Type = \(gun.typeName)"]
            + gun.inputNames.flatMap { name, input in
                layout.buttons(for: input).map { "\(name) = \(device)/Button\($0.rawButton)" }
            }
            + GunConBindings.aim.map { "\($0.name) = \(device)/\($0.sign)Axis\($0.axis.rawAxis)" }
    }

    /// Without this switch DuckStation takes a port's type from the game
    /// file but its bindings from the global one (`GetControllerSettingsLayer`
    /// in its system.cpp), which leaves a gun with nothing bound.
    nonisolated static let controllerPortsSection = ["[ControllerPorts]", "UseGameSettingsForController = true"]

    /// The complete settings file with both ports as the gun bound to the
    /// virtual sticks (gun 1 is slot 1, gun 2 slot 2).
    nonisolated static func iniText(gun: DuckStationGunType, layouts: [Int: GunLayout] = [:]) -> String {
        iniText(sections: [controllerPortsSection.joined(separator: "\n")]
            + ports.map {
                padSection(slot: $0, gun: gun, layout: layouts[$0] ?? .standard(gun.key)).joined(separator: "\n")
            })
    }

    /// The marker, then the sections, one blank line between them and no
    /// trailing newline.
    nonisolated static func iniText(sections: [String]) -> String {
        managedMarker + "\n" + sections.joined(separator: "\n\n")
    }
}
