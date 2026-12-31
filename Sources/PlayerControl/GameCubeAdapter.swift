import HIDAccess

/// What a GameCube controller has to press, by the bit its adapter gives it.
public enum GameCubeButton: Int, CaseIterable, Sendable {
    case a, b, x, y, left, right, down, up, start, z
    /// The triggers' clicks at the end of their way.
    case r, l
}

/// What one GameCube controller does.
public struct GameCubePad: Equatable, Sendable {
    public var buttons: Set<GameCubeButton> = []
    /// From -1 to 1, right and up being positive.
    public var stick = SIMD2<Float>()
    public var cStick = SIMD2<Float>()
    /// From 0 to 1.
    public var leftTrigger: Float = 0
    public var rightTrigger: Float = 0

    public init() {}
}

/// Nintendo's GameCube adapter for the Wii U. Others with a switch for the
/// Wii U say the same.
public enum GameCubeAdapter {
    public static let vendorID = 0x057E
    public static let productID = 0x0337
    public static let sockets = 4
    public static let matches = [HIDDeviceMatch.model(vendorID: vendorID, productID: productID)]
    /// Has it tell from now on.
    public static let start: [UInt8] = [0x13]

    /// Its motors only turn or rest; weaker shakes than this leave them.
    private static let weakestShake = 0.125

    public static func turnsMotor(_ strength: Double) -> Bool { strength >= weakestShake }

    /// Turns each socket's motor, or lets it rest.
    public static func shake(_ sockets: [Bool]) -> [UInt8] { [0x11] + sockets.map { $0 ? 1 : 0 } }
}

/// What the adapter says of its sockets.
public struct GameCubeAdapterReport: Sendable {
    private static let number: UInt8 = 0x21, socketSize = 9
    /// A stick's way from its middle to the edge, and a trigger's.
    private static let stickReach: Float = 100, triggerReach: Float = 180

    /// Sticks and triggers as they rest, which differs from pad to pad.
    fileprivate struct Rest: Sendable {
        let axes: [UInt8]
    }

    private let bytes: [UInt8]

    public init?(_ bytes: [UInt8]) {
        guard bytes.count >= 1 + GameCubeAdapter.sockets * Self.socketSize, bytes[0] == Self.number else { return nil }
        self.bytes = bytes
    }

    /// Nil for an empty socket.
    fileprivate func rest(at socket: Int) -> Rest? {
        let start = 1 + socket * Self.socketSize
        // With a cable or without.
        guard bytes[start] & 0x30 != 0 else { return nil }
        return Rest(axes: Array(bytes[start + 3 ..< start + Self.socketSize]))
    }

    fileprivate func pad(at socket: Int, rest: Rest) -> GameCubePad {
        let start = 1 + socket * Self.socketSize, held = Int(bytes[start + 1]) | Int(bytes[start + 2]) << 8
        func way(_ axis: Int, _ reach: Float) -> Float {
            min(max((Float(bytes[start + 3 + axis]) - Float(rest.axes[axis])) / reach, -1), 1)
        }
        var pad = GameCubePad()
        pad.buttons = Set(GameCubeButton.allCases.filter { held & 1 << $0.rawValue != 0 })
        pad.stick = SIMD2(way(0, Self.stickReach), way(1, Self.stickReach))
        pad.cStick = SIMD2(way(2, Self.stickReach), way(3, Self.stickReach))
        pad.leftTrigger = max(way(4, Self.triggerReach), 0)
        pad.rightTrigger = max(way(5, Self.triggerReach), 0)
        return pad
    }
}

/// The controllers on one adapter, by socket.
public struct GameCubeSockets: Sendable {
    private var rests = [GameCubeAdapterReport.Rest?](repeating: nil, count: GameCubeAdapter.sockets)
    /// Nil for an empty socket.
    public private(set) var pads = [GameCubePad?](repeating: nil, count: GameCubeAdapter.sockets)

    public init() {}

    public mutating func take(_ report: GameCubeAdapterReport) {
        for socket in rests.indices {
            let now = report.rest(at: socket)
            // It rests as it is plugged in, as on the console.
            rests[socket] = now == nil ? nil : rests[socket] ?? now
            pads[socket] = rests[socket].map { report.pad(at: socket, rest: $0) }
        }
    }
}
