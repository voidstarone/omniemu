import Foundation

/// Persists the player number Mamer reads from each light gun's switch
/// (PID -> player), so the classification survives restarts and device
/// re-enumeration instead of waiting for the first d-pad press every
/// session. Plain JSON in the support directory.
struct GunPlayerStore {
    private let url: URL

    init(directory: URL) {
        url = directory.appendingPathComponent("gun-players.json")
    }

    func load() -> [Int32: Int] {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Int] else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: json.compactMap { key, value in
            guard let pid = Int32(key) else { return nil }
            return (pid, value)
        })
    }

    func save(_ players: [Int32: Int]) {
        guard !players.isEmpty else { return }
        let json = Dictionary(uniqueKeysWithValues: players.map { (String($0.key), $0.value) })
        guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }
}
