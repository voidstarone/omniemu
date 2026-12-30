import CLibretro

/// A finger, or the mouse in its place, on a console's touch screen.
public struct TouchState: Equatable, Sendable {
    /// Where on the picture, -1...1 from left to right and top to bottom.
    public var x: Double
    public var y: Double
    public var isPressed: Bool

    public init(x: Double = 0, y: Double = 0, isPressed: Bool = false) {
        self.x = x
        self.y = y
        self.isPressed = isPressed
    }

    /// The mouse, whose left button touches.
    public init(_ mouse: GunState, on picture: PicturePlacement) {
        let aimed = mouse.aimed(at: picture)
        self.init(x: aimed.x, y: aimed.y, isPressed: aimed.trigger)
    }

    /// The black bars around the picture feel nothing.
    private var isTouching: Bool { isPressed && abs(x) <= 1 && abs(y) <= 1 }

    /// The answer to a core's pointer query.
    func value(forID id: UInt32) -> Int16 {
        func axis(_ value: Double) -> Int16 { Int16((min(max(value, -1), 1) * Double(Int16.max)).rounded()) }
        switch Int32(bitPattern: id) {
        case RETRO_DEVICE_ID_POINTER_X: return axis(x)
        case RETRO_DEVICE_ID_POINTER_Y: return axis(y)
        case RETRO_DEVICE_ID_POINTER_PRESSED, RETRO_DEVICE_ID_POINTER_COUNT: return isTouching ? 1 : 0
        default: return 0
        }
    }
}
