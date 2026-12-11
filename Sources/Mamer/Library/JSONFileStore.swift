import Foundation

/// Load / decode / normalise / persist scaffolding shared by the small JSON
/// stores in Application Support (favorites, per-game overrides, per-game
/// mappings). A store keeps its in-memory model and delegates the file to
/// this value.
///
/// Reading is defensive: an unreadable or undecodable file is quarantined
/// (so a later save cannot destroy the user's data) and reported as absent.
/// Loading writes only when normalisation actually changed the content.
struct JSONFileStore<Stored: Codable & Equatable> {
    let fileURL: URL
    private let fs: FileSystem
    private let label: String

    /// `label` prefixes log lines, e.g. "FavoriteStore".
    init(fileURL: URL, fs: FileSystem, label: String) {
        self.fileURL = fileURL
        self.fs = fs
        self.label = label
    }

    /// The stored value after `normalize`, or nil when there is no file or
    /// it could not be read or decoded. When `normalize` changed the
    /// decoded value, the normalised value is written back.
    func load(normalize: (Stored) -> Stored = { $0 }) -> Stored? {
        guard fs.fileExists(atPath: fileURL.path) else { return nil }
        let data: Data
        do {
            data = try fs.readData(from: fileURL)
        } catch {
            NSLog("%@ read failed: %@", label, error.localizedDescription)
            CorruptFileQuarantine.quarantine(fileAt: fileURL, data: nil, fs: fs)
            return nil
        }
        let decoded: Stored
        do {
            decoded = try JSONDecoder().decode(Stored.self, from: data)
        } catch {
            NSLog("%@ decode failed: %@", label, error.localizedDescription)
            CorruptFileQuarantine.quarantine(fileAt: fileURL, data: data, fs: fs)
            return nil
        }
        let normalized = normalize(decoded)
        if normalized != decoded {
            save(normalized)
        }
        return normalized
    }

    /// Atomic, pretty-printed write; a failure is logged and not thrown, as
    /// these stores are best-effort user preferences.
    func save(_ value: Stored) {
        do {
            try fs.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.pretty.encode(value)
            try fs.writeData(data, to: fileURL, options: .atomic)
        } catch {
            NSLog("%@ persist failed: %@", label, error.localizedDescription)
        }
    }
}
