import Foundation

/// The one Lua autoboot script MAME accepts per launch, joined from the
/// parts a launch needs. Written into the temporary directory and passed
/// via `-autoboot_script`; the launcher removes it when the game exits.
enum MAMESessionScript {
    /// Directory (under the temporary directory) holding the script.
    static let directoryName = "OmniEmuLaunchScripts"
    static let fileName = "omniemu-session.lua"

    /// Returns the script's URL, or nil when there is nothing to run or the
    /// write fails (the game then launches without the script).
    static func write(parts: [String?], fileSystem: FileSystem & TemporaryDirectoryProviding) -> URL? {
        let contents = parts.compactMap { $0 }.joined(separator: "\n")
        guard !contents.isEmpty else { return nil }
        let directory = fileSystem.temporaryDirectory.appendingPathComponent(directoryName, isDirectory: true)
        let url = directory.appendingPathComponent(fileName)
        do {
            try fileSystem.createDirectory(at: directory, withIntermediateDirectories: true)
            try fileSystem.writeData(Data(contents.utf8), to: url, options: .atomic)
            return url
        } catch {
            NSLog("MAMESessionScript: failed to write %@: %@", url.path, error.localizedDescription)
            return nil
        }
    }
}
