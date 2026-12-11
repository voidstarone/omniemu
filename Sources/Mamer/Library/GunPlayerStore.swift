import Foundation

/// Persists the player number Mamer reads from each light gun's switch
/// (PID -> player), so the classification survives restarts and device
/// re-enumeration instead of waiting for the first d-pad press every
/// session. Plain JSON in the support directory; no assignments = no file.
struct GunPlayerStore: Sendable {
    private let url: URL
    private let fileSystem: FileSystem
    private let log: @Sendable (String) -> Void

    init(directory: URL,
         fileSystem: FileSystem = DefaultFileSystem(),
         log: @escaping @Sendable (String) -> Void = { NSLog("%@", $0) }) {
        url = directory.appendingPathComponent("gun-players.json")
        self.fileSystem = fileSystem
        self.log = log
    }

    /// Stored assignments; empty when nothing was saved yet. A file that
    /// exists but cannot be read or parsed is logged and treated as empty.
    func load() -> [Int32: Int] {
        guard fileSystem.fileExists(atPath: url.path) else { return [:] }
        do {
            let data = try fileSystem.readData(from: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Int] else {
                log("Mamer gun players: \(url.lastPathComponent) is not a PID-to-player map; ignoring it")
                return [:]
            }
            return Dictionary(uniqueKeysWithValues: json.compactMap { key, value in
                guard let pid = Int32(key) else { return nil }
                return (pid, value)
            })
        } catch {
            log("Mamer gun players: cannot read \(url.lastPathComponent): \(error.localizedDescription)")
            return [:]
        }
    }

    /// Replaces the stored assignments. An empty map clears the store by
    /// deleting the file. Failures are logged; they never break input.
    func save(_ players: [Int32: Int]) {
        do {
            guard !players.isEmpty else {
                if fileSystem.fileExists(atPath: url.path) {
                    try fileSystem.removeItem(at: url)
                }
                return
            }
            let json = Dictionary(uniqueKeysWithValues: players.map { (String($0.key), $0.value) })
            let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted])
            try fileSystem.writeData(data, to: url, options: .atomic)
        } catch {
            log("Mamer gun players: cannot save \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
