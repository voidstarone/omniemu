import Foundation

/// The game list as one JSON file (`library.json`), the format earlier
/// versions kept. Now read only to import into `SQLiteLibraryRepository`;
/// also a filesystem-injectable repository for tests.
final class JSONLibraryRepository: LibraryRepository {
    let fileURL: URL
    private let fs: FileSystem

    init(fileURL: URL, fs: FileSystem) {
        self.fileURL = fileURL
        self.fs = fs
    }

    /// The stored entries, or nil when there is no file or it is
    /// unreadable. An unreadable file is copied aside first, so the next
    /// save cannot silently overwrite it.
    func load() -> [GameDefinition]? {
        guard fs.fileExists(atPath: fileURL.path) else { return nil }
        let data: Data
        do {
            data = try fs.readData(from: fileURL)
        } catch {
            NSLog("GameLibrary cache read failed: %@", error.localizedDescription)
            CorruptFileQuarantine.quarantine(fileAt: fileURL, data: nil, fs: fs)
            return nil
        }
        do {
            return try JSONDecoder().decode([GameDefinition].self, from: data)
        } catch {
            NSLog("GameLibrary cache decode failed: %@", error.localizedDescription)
            CorruptFileQuarantine.quarantine(fileAt: fileURL, data: data, fs: fs)
            return nil
        }
    }

    /// The JSON format predates scan revisions.
    func storedScanRevision() -> Int? { nil }

    func replaceAll(with entries: [GameDefinition], scanRevision: Int) {
        do {
            try fs.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(entries)
            try fs.writeData(data, to: fileURL, options: .atomic)
        } catch {
            NSLog("GameLibrary cache persist failed: %@", error.localizedDescription)
        }
    }
}
