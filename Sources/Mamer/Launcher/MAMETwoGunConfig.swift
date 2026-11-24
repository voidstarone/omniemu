import Foundation

/// Writes the MAME controller file that binds two light guns (each a
/// separate absolute mouse on macOS) to their own players.
///
/// MAME sees every HID mouse as its own MOUSECODE device: MOUSECODE_1 is
/// the merged system pointer, and the physical mice follow in SDL
/// enumeration order. On a machine with a built-in trackpad the two
/// RetroShooter-style guns typically land on MOUSECODE_3 and MOUSECODE_4.
/// Binding each lightgun port to its own MOUSECODE stops both guns from
/// driving the same crosshair through the system pointer.
///
/// The file is written idempotently into the MAME ctrlr directory and
/// passed via `-ctrlr mamer-guns` only for light gun launches, so
/// non-lightgun games keep whatever ctrlr mame.ini configures.
enum MAMETwoGunConfig {
    static let ctrlrName = "mamer-guns"

    /// MOUSECODE index of player 1's gun (SDL mouse enumeration order).
    /// Swap the two indices if the players come out reversed.
    static let player1MouseIndex = 3
    /// MOUSECODE index of player 2's gun.
    static let player2MouseIndex = 4

    /// Writes the ctrlr file when missing or changed. Returns the file URL
    /// on success (written or already current), nil on failure.
    @discardableResult
    static func ensure(in mameDirectory: URL, fileSystem: FileSystem = DefaultFileSystem()) -> URL? {
        let ctrlrDir = mameDirectory.appendingPathComponent("ctrlr", isDirectory: true)
        let url = ctrlrDir.appendingPathComponent("\(ctrlrName).cfg")
        let content = Self.contents()
        do {
            try fileSystem.createDirectory(at: ctrlrDir, withIntermediateDirectories: true)
            if let existingData = try? fileSystem.readData(from: url),
               String(data: existingData, encoding: .utf8) == content {
                return url
            }
            guard let data = content.data(using: .utf8) else { return nil }
            try fileSystem.writeData(data, to: url, options: Data.WritingOptions.atomic)
            NSLog("Mamer two-gun ctrlr written: %@", url.path)
            return url
        } catch {
            NSLog("Mamer two-gun ctrlr write failed: %@", error.localizedDescription)
            return nil
        }
    }

    /// The ctrlr XML. Port names mirror the QMamehook onemouse file this
    /// replaces; analog bindings use the MOUSECODE_<n>_X/Y tokens MAME's
    /// ctrlr format understands.
    static func contents() -> String {
        """
        <?xml version="1.0"?>
        <!-- Mamer-generated two-gun setup: each light gun (a separate absolute
             mouse) drives its own player, so both guns work independently.
             MOUSECODE_1 is the merged system pointer and stays unused.
             If players come out swapped, flip the MOUSECODE indices below
             (P1 uses \(player1MouseIndex), P2 uses \(player2MouseIndex)). -->
        <mameconfig version="10">
            <system name="default">
                <input>
                    <port type="P1_LIGHTGUN_X">
                        <newseq type="standard">MOUSECODE_\(player1MouseIndex)_X</newseq>
                    </port>
                    <port type="P1_LIGHTGUN_Y">
                        <newseq type="standard">MOUSECODE_\(player1MouseIndex)_Y</newseq>
                    </port>
                    <port type="P1_BUTTON1">
                        <newseq type="standard">MOUSECODE_\(player1MouseIndex)_BUTTON1</newseq>
                    </port>
                    <port type="P2_LIGHTGUN_X">
                        <newseq type="standard">MOUSECODE_\(player2MouseIndex)_X</newseq>
                    </port>
                    <port type="P2_LIGHTGUN_Y">
                        <newseq type="standard">MOUSECODE_\(player2MouseIndex)_Y</newseq>
                    </port>
                    <port type="P2_BUTTON1">
                        <newseq type="standard">MOUSECODE_\(player2MouseIndex)_BUTTON1</newseq>
                    </port>
                </input>
            </system>
        </mameconfig>
        """
    }
}
