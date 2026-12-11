import Foundation

/// Writes DuckStation per-game controller settings for light-gun games:
/// both ports become GunCon bound to the MamerGunHID virtual sticks.
///
/// DuckStation's GunCon has no absolute-pointer binding; the `Relative*`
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
    static let managedMarker = "# Managed by Mamer (DuckStation gun bindings) - do not edit."

    private let settingsDirectory: URL
    private let fileSystem: FileSystem
    private let reader: EmulatorConfigFileReader

    init(
        settingsDirectory: URL = DuckStationGunConfigWriter.defaultSettingsDirectory(),
        fileSystem: FileSystem = DefaultFileSystem()
    ) {
        self.settingsDirectory = settingsDirectory
        self.fileSystem = fileSystem
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    /// DuckStation reads per-game settings from `<serial>.ini` inside
    /// `~/Library/Application Support/DuckStation/gamesettings`.
    nonisolated static func defaultSettingsDirectory(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        home
            .appendingPathComponent("Library/Application Support/DuckStation/gamesettings", isDirectory: true)
    }

    /// DuckStation reads `<serial>.ini` on boot, so the file is written
    /// (or removed) before every launch.
    func prepareForLaunch(of game: GameDefinition, lightGuns: Bool) {
        write(for: game, lightGuns: lightGuns)
    }

    /// Enables GunCon on both ports before a light-gun launch, and removes
    /// the managed file again when a game launches without guns (so a
    /// gun-game started with guns off falls back to the global pad type).
    func write(for game: GameDefinition, lightGuns: Bool) {
        guard let serial = game.serial?.uppercased(), !serial.isEmpty else {
            NSLog("Mamer DuckStation: no serial for %@, cannot write gun settings", game.title)
            return
        }
        let url = settingsDirectory.appendingPathComponent("\(serial).ini")

        if !lightGuns {
            if isManaged(url) {
                try? fileSystem.removeItem(at: url)
            }
            return
        }

        if fileSystem.fileExists(atPath: url.path), !isManaged(url) {
            NSLog("Mamer DuckStation: %@ exists and is not Mamer-managed, leaving it alone", url.lastPathComponent)
            return
        }

        do {
            try fileSystem.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
            let data = Data(Self.iniText.utf8)
            try fileSystem.writeData(data, to: url, options: .atomic)
        } catch {
            NSLog("Mamer DuckStation: failed to write gun settings %@: %@", url.path, error.localizedDescription)
        }
    }

    /// True when the file is readable UTF-8 text carrying the marker.
    /// Missing, unreadable and undecodable files are all "not managed":
    /// they are never replaced or removed.
    private func isManaged(_ url: URL) -> Bool {
        reader.read(url).text?.contains(Self.managedMarker) ?? false
    }

    /// GunCon buttons on a virtual stick, in the order they are written.
    /// Trigger = gun trigger, A = side/pedal, B = magazine, Shoot
    /// Offscreen = the reload key (games reload by shooting away from the
    /// screen).
    nonisolated static let buttonBindings: [(name: String, button: GunPadButton)] = [
        ("Trigger", .faceSouth),
        ("A", .faceEast),
        ("B", .faceWest),
        ("ShootOffscreen", .faceNorth),
    ]

    /// Controller ports DuckStation exposes; pad N is played by gun slot N.
    nonisolated static let ports = 1...2

    /// One `[PadN]` section: GunCon bound to a slot's virtual stick by its
    /// SDL GUID, raw buttons and raw axes. Stick X/Y are absolute, so the
    /// half-axis bindings track 1:1.
    nonisolated static func padSection(slot: Int) -> [String] {
        let device = "SDL-\(GunSDLIdentity.stickGuid(slot: slot))"
        return ["[Pad\(slot)]", "Type = GunCon"]
            + buttonBindings.map { "\($0.name) = \(device)/Button\($0.button.rawButton)" }
            + GunConBindings.aim.map { "\($0.name) = \(device)/\($0.sign)Axis\($0.axis.rawAxis)" }
    }

    /// The complete settings file: the marker, then both ports as GunCon
    /// bound to the virtual sticks (gun 1 is slot 1, gun 2 slot 2), one
    /// blank line between the sections and no trailing newline.
    nonisolated static var iniText: String {
        let sections = ports.map { padSection(slot: $0).joined(separator: "\n") }
        return managedMarker + "\n" + sections.joined(separator: "\n\n")
    }
}
