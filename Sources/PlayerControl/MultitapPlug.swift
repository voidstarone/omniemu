/// What plugs a multitap into a console, as OmniEmu hands it over on the
/// player's command line. Only the player knows who has something to play
/// with, and a multitap nobody needs stops some games from working.
public struct MultitapPlug: Equatable, Sendable {
    public static let option = "--multitap"
    /// Instead of the plugs, where the user or the game wants none.
    public static let off = "off"

    /// The first player without a place unless it is plugged in.
    public let firstPlayer: Int
    /// Libretro device by port, counted from 0.
    public let devices: [Int: Int]
    /// The core's options.
    public let options: [String: String]

    public init(firstPlayer: Int, devices: [Int: Int] = [:], options: [String: String] = [:]) {
        self.firstPlayer = firstPlayer
        self.devices = devices
        self.options = options
    }
}

/// Written as "3:1=257" or "3:2=517;some_option=enabled": numbers are ports.
extension MultitapPlug {
    public var arguments: [String] {
        let pairs = devices.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            + options.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        return [Self.option, "\(firstPlayer):" + pairs.joined(separator: ";")]
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let player = Int(parts[0]), player > 1 else { return nil }
        var devices: [Int: Int] = [:]
        var options: [String: String] = [:]
        for pair in parts[1].split(separator: ";") {
            let sides = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard sides.count == 2 else { return nil }
            if let port = Int(sides[0]) {
                guard port >= 0, let device = Int(sides[1]), device >= 0 else { return nil }
                devices[port] = device
            } else {
                options[sides[0]] = sides[1]
            }
        }
        self.init(firstPlayer: player, devices: devices, options: options)
    }
}
