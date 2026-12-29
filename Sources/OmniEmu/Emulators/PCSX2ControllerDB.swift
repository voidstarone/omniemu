import Foundation

/// Gives PCSX2 SDL mappings for the gun pads, so PCSX2's controller
/// lists show them as "RS3 Reaper P1/P2" with a gamepad layout even when
/// PCSX2 is started by hand (no OmniEmu launch environment).
///
/// PCSX2 hands SDL exactly one controller DB: `game_controller_db.txt`
/// in its data folder if present, else the bundled copy. So the user-folder
/// file must carry the whole bundled DB plus our lines:
/// - no user file: OmniEmu creates one (header-marked) from the bundled DB;
///   marked files are regenerated on every install so PCSX2 updates to
///   the bundled DB flow through;
/// - a user's own file (no header): only OmniEmu's marked block inside it
///   is added or replaced.
final class PCSX2ControllerDBWriter: EmulatorGunConfigurator {
    /// First line of a file OmniEmu generated from the bundled DB.
    nonisolated static let managedHeader = "# Managed by OmniEmu: PCSX2 bundled controller DB + RS3 Reaper gun pads. Regenerated on launch."
    /// How a file generated when the app was called Mamer begins.
    nonisolated static let oldManagedHeader = "# Managed by Mamer:"
    nonisolated static let blockBegin = "# --- OmniEmu RS3 Reaper gun pads begin ---"
    /// The marks around the block from when the app was called Mamer.
    nonisolated static let oldBlockMarks = ("# --- Mamer RS3 Reaper gun pads begin ---", "# --- Mamer RS3 Reaper gun pads end ---")
    nonisolated static let blockEnd = "# --- OmniEmu RS3 Reaper gun pads end ---"

    private let databaseURL: URL
    private let bundledDatabaseURL: URL
    private let fileSystem: FileSystem
    private let reader: EmulatorConfigFileReader

    init(
        databaseURL: URL,
        bundledDatabaseURL: URL,
        fileSystem: FileSystem
    ) {
        self.databaseURL = databaseURL
        self.bundledDatabaseURL = bundledDatabaseURL
        self.fileSystem = fileSystem
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    /// `~/Library/Application Support/PCSX2/game_controller_db.txt`, the
    /// user-folder DB PCSX2 prefers over its bundled one.
    nonisolated static func defaultDatabaseURL(
        home: URL
    ) -> URL {
        home
            .appendingPathComponent("Library/Application Support/PCSX2/game_controller_db.txt")
    }

    /// Bundled DB inside the app: `<App>.app/Contents/Resources/` next to
    /// `Contents/MacOS/<executable>`.
    nonisolated static func bundledDatabaseURL(executable: String) -> URL {
        URL(fileURLWithPath: executable)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/game_controller_db.txt")
    }

    /// OmniEmu's block: one mapping per gun pad. "Mac OS X" is the platform
    /// tag the bundled DB uses; SDL3 accepts it for macOS.
    nonisolated static var block: [String] {
        [blockBegin]
            + GunSDLIdentity.slots.map { GunGamepadMapping.padMapping(slot: $0, platform: "Mac OS X") }
            + [blockEnd]
    }

    /// PCSX2 hands SDL the controller DB at startup, so it is reinstalled
    /// before every launch. The DB is global, not per game: both
    /// arguments are ignored.
    func prepareForLaunch(of game: GameDefinition, lightGuns: Bool) {
        install()
    }

    func install() {
        let existing: String?
        switch reader.read(databaseURL) {
        case .text(let text):
            existing = text
        case .missing:
            existing = nil
        case .unreadable(let reason):
            // The user's DB is there but could not be read: generating a
            // fresh one over it would destroy their mappings.
            NSLog("OmniEmu PCSX2: cannot read controller DB %@ (%@); leaving it untouched, gun pad names not installed", databaseURL.path, reason)
            return
        case .notUTF8:
            NSLog("OmniEmu PCSX2: controller DB %@ is not UTF-8 text; leaving it untouched, gun pad names not installed", databaseURL.path)
            return
        }

        let base: String
        if let existing, ![Self.managedHeader, Self.oldManagedHeader].contains(where: existing.hasPrefix) {
            base = Self.removingBlock(from: existing)
        } else if let bundled = readBundledDatabase() {
            base = Self.managedHeader + "\n" + bundled
        } else {
            return
        }
        var text = base
        if !text.hasSuffix("\n") { text += "\n" }
        text += Self.block.joined(separator: "\n") + "\n"
        guard text != existing else { return }
        do {
            try fileSystem.writeData(Data(text.utf8), to: databaseURL, options: .atomic)
        } catch {
            NSLog("OmniEmu PCSX2: failed to write controller DB %@: %@", databaseURL.path, error.localizedDescription)
        }
    }

    /// The bundled DB's text, or nil (logged with the actual reason).
    /// Without it a generated file would hide every other controller's
    /// mapping from PCSX2, so the caller leaves things alone.
    private func readBundledDatabase() -> String? {
        switch reader.read(bundledDatabaseURL) {
        case .text(let text):
            return text
        case .missing:
            NSLog("OmniEmu PCSX2: bundled controller DB missing at %@; gun pad names not installed", bundledDatabaseURL.path)
        case .unreadable(let reason):
            NSLog("OmniEmu PCSX2: cannot read bundled controller DB %@ (%@); gun pad names not installed", bundledDatabaseURL.path, reason)
        case .notUTF8:
            NSLog("OmniEmu PCSX2: bundled controller DB %@ is not UTF-8 text; gun pad names not installed", bundledDatabaseURL.path)
        }
        return nil
    }

    /// `text` without OmniEmu's marked block (and nothing else).
    nonisolated static func removingBlock(from text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        for (begin, end) in [(blockBegin, blockEnd), oldBlockMarks] {
            if let start = lines.firstIndex(of: begin), let end = lines[start...].firstIndex(of: end) {
                lines.removeSubrange(start...end)
            }
        }
        return lines.joined(separator: "\n")
    }
}
