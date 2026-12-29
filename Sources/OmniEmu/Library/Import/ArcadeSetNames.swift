import Foundation

/// Knows ROM sets by their short names. Blocks on disk I/O.
protocol ArcadeSetNaming: Sendable {
    /// A game MAME runs.
    func isArcadeSet(_ name: String) -> Bool
    /// Files several arcade games share, which are none themselves.
    func isArcadeBIOS(_ name: String) -> Bool
    func isNeoGeoSet(_ name: String) -> Bool
}

/// From the machine list MAME wrote when it last scanned, and the Neo Geo
/// table that comes with OmniEmu. Read on first use.
final class ArcadeSetNamesImpl: ArcadeSetNaming, @unchecked Sendable {
    private let cacheDirectory: URL
    private let neoGeoTable: URL?
    private let files: FileReading
    private let lock = NSLock()
    private var machines: [String: Bool]?
    private var neoGeo: Set<String>?

    init(cacheDirectory: URL, neoGeoTable: URL?, files: FileReading) {
        self.cacheDirectory = cacheDirectory
        self.neoGeoTable = neoGeoTable
        self.files = files
    }

    func isArcadeSet(_ name: String) -> Bool { machine(name) == false }
    func isArcadeBIOS(_ name: String) -> Bool { machine(name) == true }

    func isNeoGeoSet(_ name: String) -> Bool {
        lock.withLock {
            if neoGeo == nil {
                let text = neoGeoTable.flatMap { try? files.readData(from: $0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
                neoGeo = Set(text.split(separator: "\n").compactMap { $0.split(separator: "\t").first.map(String.init) })
            }
            return neoGeo?.contains(name.lowercased()) == true
        }
    }

    /// Whether the machine is a BIOS set; nil when MAME has none by the name.
    private func machine(_ name: String) -> Bool? {
        lock.withLock {
            if machines == nil { machines = readMachines() }
            return machines?[name.lowercased()]
        }
    }

    private struct Machine: Decodable {
        let name: String
        let isBios: Bool
    }

    /// Nil while there is no list yet, so that a later one counts.
    private func readMachines() -> [String: Bool]? {
        let lists = ((try? files.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil, options: [])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("machines-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
        return lists.lazy.compactMap { [files] list in
            (try? files.readData(from: list)).flatMap { try? JSONDecoder().decode([Machine].self, from: $0) }
        }.first.map { Dictionary($0.map { ($0.name.lowercased(), $0.isBios) }, uniquingKeysWith: { first, _ in first }) }
    }
}
