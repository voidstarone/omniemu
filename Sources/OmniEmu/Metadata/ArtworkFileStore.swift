import Foundation

/// One directory of per-game image files laid out
/// `<emulatorID>/<shortName>.<ext>`, the layout `ArtworkResolver` probes.
/// Used twice: for downloaded artwork and for the user's own images.
struct ArtworkFileStore: Sendable {
    let directory: URL
    let fs: FileSystem

    private static let extensions = ["png", "jpg", "jpeg"]

    /// Writes the image under the extension its bytes call for and removes
    /// the game's files of other extensions, so the resolver can never
    /// pick up a stale one. Short names may contain a subdirectory
    /// (RetroArch uses "<console>/<label>").
    @discardableResult
    func write(_ data: Data, emulatorID: String, shortName: String) throws -> URL {
        let fileExtension = ImageFormat.detect(data)?.fileExtension ?? "png"
        let destination = url(emulatorID: emulatorID, shortName: shortName, fileExtension: fileExtension)
        try fs.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fs.writeData(data, to: destination, options: .atomic)
        for other in existing(emulatorID: emulatorID, shortName: shortName) where other != destination {
            try? fs.removeItem(at: other)
        }
        return destination
    }

    func existing(emulatorID: String, shortName: String) -> [URL] {
        Self.extensions
            .map { url(emulatorID: emulatorID, shortName: shortName, fileExtension: $0) }
            .filter { fs.fileExists(atPath: $0.path) }
    }

    func remove(emulatorID: String, shortName: String) {
        for file in existing(emulatorID: emulatorID, shortName: shortName) {
            try? fs.removeItem(at: file)
        }
    }

    private func url(emulatorID: String, shortName: String, fileExtension: String) -> URL {
        directory.appendingPathComponent(emulatorID).appendingPathComponent("\(shortName).\(fileExtension)")
    }
}

/// Image types the grid can show, recognised by their leading bytes. Also
/// how a download is told apart from an error page served with HTTP 200.
enum ImageFormat {
    case png, jpeg

    var fileExtension: String {
        self == .png ? "png" : "jpg"
    }

    static func detect(_ data: Data) -> ImageFormat? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return .png }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        return nil
    }
}

extension ArtworkFileStore {
    /// Gives a game's image to its new identity, unless that has one; true
    /// when it did. The old file goes only once the new one is written.
    func carry(_ move: GameDataMove) -> Bool {
        let (from, to) = (move.from, move.to)
        guard let file = existing(emulatorID: from.emulatorID, shortName: from.shortName).first,
              existing(emulatorID: to.emulatorID, shortName: to.shortName).isEmpty else { return false }
        do {
            try write(fs.readData(from: file), emulatorID: to.emulatorID, shortName: to.shortName)
            remove(emulatorID: from.emulatorID, shortName: from.shortName)
            return true
        } catch {
            NSLog("Artwork: cannot move %@: %@", file.path, error.localizedDescription)
            return false
        }
    }
}
