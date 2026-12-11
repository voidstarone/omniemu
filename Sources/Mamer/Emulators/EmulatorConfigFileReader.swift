import Foundation

/// What reading a user-owned emulator config file produced. The cases are
/// kept apart because they call for different handling: a missing file may
/// be created, but a file that exists and cannot be read or decoded must
/// never be treated as absent (and overwritten).
enum EmulatorConfigText: Equatable {
    /// No file at the path.
    case missing
    /// The file exists but reading it failed (permissions, I/O).
    case unreadable(reason: String)
    /// The file was read but is not valid UTF-8.
    case notUTF8
    case text(String)

    /// The decoded contents, nil for every failure case.
    var text: String? {
        if case .text(let text) = self { return text }
        return nil
    }

    /// True when a file is present at the path, readable or not.
    var fileExists: Bool {
        self != .missing
    }
}

/// Reads emulator config files as UTF-8 text through the injected
/// filesystem; shared by the gun-config writers so they classify read
/// failures the same way.
struct EmulatorConfigFileReader {
    let fileSystem: FileSystem

    func read(_ url: URL) -> EmulatorConfigText {
        let data: Data
        do {
            data = try fileSystem.readData(from: url)
        } catch {
            guard fileSystem.fileExists(atPath: url.path) else { return .missing }
            return .unreadable(reason: error.localizedDescription)
        }
        guard let text = String(data: data, encoding: .utf8) else { return .notUTF8 }
        return .text(text)
    }
}
