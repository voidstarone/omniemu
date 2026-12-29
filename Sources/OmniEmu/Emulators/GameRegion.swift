import Foundation

/// The region a console game was made for, where the console minds. Only
/// what a game's name or serial tells for sure.
enum GameRegion: Sendable {
    case japan, usa, europe

    private static let byTag: [String: GameRegion] = [
        "Japan": .japan, "Asia": .japan, "Korea": .japan, "China": .japan,
        "USA": .usa, "Canada": .usa, "Brazil": .usa,
        "Europe": .europe, "Australia": .europe, "Spain": .europe, "France": .europe, "Germany": .europe,
        "Italy": .europe, "Russia": .europe, "Netherlands": .europe, "Sweden": .europe, "Poland": .europe,
    ]

    /// From a file name with a region tag, or a PlayStation serial in it.
    init?(fileName: String) {
        if let region = DiscNaming.region(in: fileName).flatMap({ Self.byTag[$0] })
            ?? DiscSerial.fromFilename(fileName).flatMap(GameRegion.init(serial:)) {
            self = region
        } else {
            return nil
        }
    }

    /// Sony's serials name the region in their third letter: SLUS, SCES,
    /// SLPM.
    init?(serial: String) {
        guard serial.hasPrefix("S"), serial.count > 3 else { return nil }
        switch serial.dropFirst(2).first {
        case "U": self = .usa
        case "E": self = .europe
        case "P", "K", "A": self = .japan
        default: return nil
        }
    }
}
