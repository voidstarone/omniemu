import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The scans of one release's box besides its front, by file name.
struct BoxScanFiles: Codable, Equatable, Sendable {
    /// LaunchBox's name of the market; empty when the two are from different
    /// ones.
    var region: String
    var back: String?
    var spine: String?
}

/// Knows which scans there are of a game's boxes.
protocol BoxScanLookup: Sendable {
    /// Every release's scans of the first of `titles` known on the console.
    func boxScans(consoleKey: String, titles: [String]) async -> AgentLookup<[BoxScanFiles]>
}

/// The scans themselves. Either may be missing.
struct BoxScans: Equatable, Sendable {
    var back: Data?
    var spine: Data?
}

/// Finds the back and the spine of a game's box.
@MainActor
protocol BoxScanFinding: AnyObject {
    /// Nil when no source has any, or none could be reached.
    func boxScans(for game: GameDefinition) async -> BoxScans?
}

/// Picks the release whose box goes with the game's own cover.
enum BoxScanChoice {
    private static let northAmerica = ["North America", "United States", "Canada", "World"]
    private static let europe = [
        "Europe", "United Kingdom", "World", "Australia", "Oceania", "Germany", "France", "Spain", "Italy", "The Netherlands",
    ]
    private static let japan = ["Japan", "Asia", "World"]

    static func best(of scans: [BoxScanFiles], for query: AgentQuery) -> BoxScanFiles? {
        let order = (market(of: query) ?? []) + northAmerica + europe + japan
        func rank(_ files: BoxScanFiles) -> Int { order.firstIndex(of: files.region) ?? order.count }
        // The first of equals: `min` keeps it.
        return scans.min { rank($0) < rank($1) }
    }

    /// From the disc's serial, else from the region tag dumps carry.
    private static func market(of query: AgentQuery) -> [String]? {
        if let serial = query.serial?.uppercased(), let market = market(ofSerial: serial, consoleKey: query.game.consoleKey) {
            return market
        }
        let names = [query.game.title, query.game.shortName, query.game.mediaURL.lastPathComponent]
        let tags: [(String, [String])] = [("(USA", northAmerica), ("(Europe", europe), ("(Japan", japan)]
        return tags.first { tag, _ in names.contains { $0.contains(tag) } }?.1
    }

    private static func market(ofSerial serial: String, consoleKey: String) -> [String]? {
        if [DolphinProvider.gameCube.key, DolphinProvider.wii.key].contains(consoleKey) {
            switch serial.dropFirst(3).first {
            case "E": return northAmerica
            case "J": return japan
            case nil: return nil
            default: return europe
            }
        }
        // Sony's: SLUS and BLUS, SLES and BCES, SLPM and BLJM.
        guard ["psx", "ps2", "ps3", "psp"].contains(consoleKey) else { return nil }
        switch serial.dropFirst(2).first {
        case "U": return northAmerica
        case "E": return europe
        case "P", "J": return japan
        default: return nil
        }
    }
}

/// Downloads LaunchBox's scans and keeps them on disk, no larger than they
/// are shown.
struct BoxScanStore: Sendable {
    static let maximumPixels = 1600

    let directory: URL
    let http: HTTPClient
    let fs: FileSystem

    func image(named name: String) async -> Data? {
        // The names come from a download; none may lead out of the folder.
        guard name.wholeMatch(of: /[A-Za-z0-9_-]+\.[A-Za-z]+/) != nil else { return nil }
        let file = directory.appendingPathComponent(name)
        if let kept = try? fs.readData(from: file), ImageFormat.detect(kept) != nil { return kept }
        guard let url = URL(string: "https://images.launchbox-app.com/\(name)"),
              case .ok(let data) = await http.get(url), ImageFormat.detect(data) != nil else { return nil }
        let image = Self.shrunk(data)
        do {
            try fs.createDirectory(at: directory, withIntermediateDirectories: true)
            try fs.writeData(image, to: file, options: .atomic)
        } catch {
            NSLog("Box scans: cannot keep %@: %@", name, error.localizedDescription)
        }
        return image
    }

    /// Some scans are 8000 pixels high.
    static func shrunk(_ data: Data) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) > maximumPixels,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maximumPixels,
              ] as CFDictionary) else { return data }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return data }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : data
    }
}

/// Looks a game's scans up and fetches the best ones.
struct BoxScanFinder: Sendable {
    let lookup: BoxScanLookup
    let store: BoxScanStore
    /// False for games the user keeps the source away from.
    let covers: @Sendable (GameDefinition) -> Bool

    func scans(for query: AgentQuery) async -> BoxScans? {
        guard covers(query.game),
              case .found(let releases) = await lookup.boxScans(consoleKey: query.game.consoleKey, titles: query.titles),
              let files = BoxScanChoice.best(of: releases, for: query) else { return nil }
        async let back = image(files.back)
        async let spine = image(files.spine)
        let scans = await BoxScans(back: back, spine: spine)
        return scans == BoxScans() ? nil : scans
    }

    private func image(_ name: String?) async -> Data? {
        guard let name else { return nil }
        return await store.image(named: name)
    }
}
