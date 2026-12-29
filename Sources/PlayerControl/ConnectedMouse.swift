/// One of the Mac's mice. The trackpad is not among them: it does not report
/// movement the way mice do, so it cannot be read by itself.
public typealias MouseID = HardwareUnit

/// A mouse that can be given to a player.
public struct ConnectedMouse: Codable, Equatable, Sendable {
    public var id: MouseID
    /// No other has the same.
    public var name: String

    public init(id: MouseID, name: String) {
        self.id = id
        self.name = name
    }

    /// The mice among everything connected, each once.
    public static func all(among devices: [ComputerKeyboard.Candidate]) -> [ConnectedMouse] {
        var found: [ConnectedMouse] = []
        for device in devices where device.isMouse && !device.isBuiltIn && !device.isVirtual {
            guard let name = device.name, !name.isEmpty, !found.contains(where: { $0.id == device.unit }) else { continue }
            found.append(ConnectedMouse(id: device.unit, name: name))
        }
        found.sort { ($0.name, $0.id.text) < ($1.name, $1.id.text) }
        return found.map { mouse in
            let same = found.filter { $0.name == mouse.name }
            guard same.count > 1, let place = same.firstIndex(of: mouse) else { return mouse }
            return ConnectedMouse(id: mouse.id, name: "\(mouse.name) \(place + 1)")
        }
    }
}

/// Which mouse a player has to themselves, on the player's command line:
/// "--mouse 2:46d-c08b-14100000-".
public enum MouseOption {
    public static let name = "--mouse"

    public static func arguments(for mice: [Int: MouseID]) -> [String] {
        mice.sorted { $0.key < $1.key }.flatMap { [name, "\($0.key):\($0.value.text)"] }
    }

    public static func parse(_ text: String) -> (player: Int, mouse: MouseID)? {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let player = Int(parts[0]), player > 0, let mouse = MouseID(text: parts[1]) else { return nil }
        return (player, mouse)
    }
}
