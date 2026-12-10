import Foundation

/// Gives PCSX2 SDL mappings for the gun pads, so PCSX2's controller
/// lists show them as "RS3 Reaper P1/P2" with a gamepad layout even when
/// PCSX2 is started by hand (no Mamer launch environment).
///
/// PCSX2 hands SDL exactly one controller DB: `game_controller_db.txt`
/// in its data folder if present, else the bundled copy. So the user-folder
/// file must carry the whole bundled DB plus our lines:
/// - no user file: Mamer creates one (header-marked) from the bundled DB;
///   marked files are regenerated on every install so PCSX2 updates to
///   the bundled DB flow through;
/// - a user's own file (no header): only Mamer's marked block inside it
///   is added or replaced.
final class PCSX2ControllerDBWriter {
    /// First line of a file Mamer generated from the bundled DB.
    nonisolated static let managedHeader = "# Managed by Mamer: PCSX2 bundled controller DB + RS3 Reaper gun pads. Regenerated on launch."
    nonisolated static let blockBegin = "# --- Mamer RS3 Reaper gun pads begin ---"
    nonisolated static let blockEnd = "# --- Mamer RS3 Reaper gun pads end ---"

    private let databaseURL: URL
    private let bundledDatabaseURL: URL
    private let fileSystem: FileSystem

    init(
        databaseURL: URL = PCSX2ControllerDBWriter.defaultDatabaseURL(),
        bundledDatabaseURL: URL,
        fileSystem: FileSystem = DefaultFileSystem()
    ) {
        self.databaseURL = databaseURL
        self.bundledDatabaseURL = bundledDatabaseURL
        self.fileSystem = fileSystem
    }

    /// `~/Library/Application Support/PCSX2/game_controller_db.txt`, the
    /// user-folder DB PCSX2 prefers over its bundled one.
    nonisolated static func defaultDatabaseURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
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

    /// Mamer's block: one mapping per gun pad. "Mac OS X" is the platform
    /// tag the bundled DB uses; SDL3 accepts it for macOS.
    nonisolated static var block: [String] {
        [blockBegin]
            + GunSDLIdentity.slots.map { GunGamepadMapping.padMapping(slot: $0, platform: "Mac OS X") }
            + [blockEnd]
    }

    func install() {
        let existing = readText(databaseURL)
        let base: String
        if let existing, !existing.hasPrefix(Self.managedHeader) {
            base = Self.removingBlock(from: existing)
        } else if let bundled = readText(bundledDatabaseURL) {
            base = Self.managedHeader + "\n" + bundled
        } else {
            // Without the bundled DB a generated file would hide every
            // other controller's mapping from PCSX2; leave things alone.
            NSLog("Mamer PCSX2: bundled controller DB missing at %@; gun pad names not installed", bundledDatabaseURL.path)
            return
        }
        var text = base
        if !text.hasSuffix("\n") { text += "\n" }
        text += Self.block.joined(separator: "\n") + "\n"
        guard text != existing else { return }
        do {
            try fileSystem.writeData(Data(text.utf8), to: databaseURL, options: .atomic)
        } catch {
            NSLog("Mamer PCSX2: failed to write controller DB %@: %@", databaseURL.path, error.localizedDescription)
        }
    }

    /// `text` without Mamer's marked block (and nothing else).
    nonisolated static func removingBlock(from text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        if let start = lines.firstIndex(of: blockBegin),
           let end = lines[start...].firstIndex(of: blockEnd) {
            lines.removeSubrange(start...end)
        }
        return lines.joined(separator: "\n")
    }

    private func readText(_ url: URL) -> String? {
        guard let data = try? fileSystem.readData(from: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
