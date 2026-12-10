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
final class DuckStationGunConfigWriter {
    /// First line of every file this type writes; presence decides whether
    /// the file is managed (safe to replace or remove).
    static let managedMarker = "# Managed by Mamer (DuckStation gun bindings) - do not edit."

    private let settingsDirectory: URL
    private let fileSystem: FileSystem

    init(
        settingsDirectory: URL = DuckStationGunConfigWriter.defaultSettingsDirectory(),
        fileSystem: FileSystem = DefaultFileSystem()
    ) {
        self.settingsDirectory = settingsDirectory
        self.fileSystem = fileSystem
    }

    /// DuckStation reads per-game settings from `<serial>.ini` inside
    /// `~/Library/Application Support/DuckStation/gamesettings`.
    nonisolated static func defaultSettingsDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DuckStation/gamesettings", isDirectory: true)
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
            if Self.isManaged(fileSystem: fileSystem, url: url) {
                try? fileSystem.removeItem(at: url)
            }
            return
        }

        if fileSystem.fileExists(atPath: url.path), !Self.isManaged(fileSystem: fileSystem, url: url) {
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

    private static func isManaged(fileSystem: FileSystem, url: URL) -> Bool {
        guard let data = try? fileSystem.readData(from: url),
              let text = String(data: data, encoding: .utf8) else { return false }
        return text.contains(managedMarker)
    }

    /// The complete settings file: both ports as GunCon, bound to the
    /// virtual sticks. Trigger = gun trigger, A = side/pedal, B = magazine,
    /// Shoot Offscreen = the reload key (games reload by shooting away from
    /// the screen). Axes: stick X/Y are absolute, so the half-axis bindings
    /// track 1:1. Gun 1 is slot 1, gun 2 slot 2.
    nonisolated static var iniText: String {
        let gun1 = GunSDLIdentity.stickGuid(slot: 1)
        let gun2 = GunSDLIdentity.stickGuid(slot: 2)
        return """
        \(managedMarker)
        [Pad1]
        Type = GunCon
        Trigger = SDL-\(gun1)/Button0
        A = SDL-\(gun1)/Button1
        B = SDL-\(gun1)/Button2
        ShootOffscreen = SDL-\(gun1)/Button3
        RelativeLeft = SDL-\(gun1)/-Axis0
        RelativeRight = SDL-\(gun1)/+Axis0
        RelativeUp = SDL-\(gun1)/-Axis1
        RelativeDown = SDL-\(gun1)/+Axis1

        [Pad2]
        Type = GunCon
        Trigger = SDL-\(gun2)/Button0
        A = SDL-\(gun2)/Button1
        B = SDL-\(gun2)/Button2
        ShootOffscreen = SDL-\(gun2)/Button3
        RelativeLeft = SDL-\(gun2)/-Axis0
        RelativeRight = SDL-\(gun2)/+Axis0
        RelativeUp = SDL-\(gun2)/-Axis1
        RelativeDown = SDL-\(gun2)/+Axis1
        """
    }
}
