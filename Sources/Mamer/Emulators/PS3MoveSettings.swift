import Foundation

/// Readies files a core reads by itself, which its options cannot set.
protocol LibretroLaunchPreparing: Sendable {
    /// `gun` is what the coming launch plays with, nil without guns.
    func prepare(gun: LibretroLightGun?) throws
}

/// Turns PlayStation Move on in the built-in player's RPCS3 for gun games,
/// and off for the others, which might ask for a camera otherwise.
///
/// The core has no option for it, but keeps what it finds in its own
/// `config.yml`, where RPCS3's recommended settings for a game still apply
/// on top. "Fake" Moves are pads, which the guns act as (see `MovePad` in
/// the player).
struct PS3MoveSettingsImpl: LibretroLaunchPreparing {
    /// The core's folder within the player's system folder.
    let directory: URL
    let fileSystem: FileSystem

    func prepare(gun: LibretroLightGun?) throws {
        let file = directory.appendingPathComponent("config.yml")
        let current = EmulatorConfigFileReader(fileSystem: fileSystem).read(file)
        // Starting afresh would lose what is in a file that cannot be read.
        if case .unreadable = current { return }
        let settings = Self.settings(base: current.text ?? "", usesMove: gun?.key == ConsoleGunCatalog.moveKey)
        try fileSystem.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileSystem.writeData(Data(settings.utf8), to: file, options: .atomic)
    }

    private static func settings(base: String, usesMove: Bool) -> String {
        YAMLSectionEditor.setting(
            [
                ("Camera", usesMove ? "Fake" : "\"Null\""),
                ("Camera type", usesMove ? "PS Eye" : "Unknown"),
                ("Move", usesMove ? "Fake" : "\"Null\""),
            ],
            inSection: "Input/Output",
            of: base
        )
    }
}
