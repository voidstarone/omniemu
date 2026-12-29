/// A mouse input among the sources of a keyboard's layout. Its numbers follow
/// the key codes, which stay below 256.
public enum MouseSource: Hashable, Sendable {
    /// Counted from 0: left, right, middle, then any others.
    case button(Int)
    case right, left, down, up

    private static let motions: [MouseSource] = [.right, .left, .down, .up]
    private static let firstMotion = 1000, firstButton = 1100

    public var number: Int {
        switch self {
        case .right: Self.firstMotion
        case .left: Self.firstMotion + 1
        case .down: Self.firstMotion + 2
        case .up: Self.firstMotion + 3
        case .button(let button): Self.firstButton + button
        }
    }

    public init?(number: Int) {
        if number >= Self.firstButton {
            self = .button(number - Self.firstButton)
        } else if let motion = Self.motions.first(where: { $0.number == number }) {
            self = motion
        } else {
            return nil
        }
    }

    /// Whether it is the mouse moving, not a button.
    public var isMotion: Bool { Self.motions.contains(self) }
}

extension PlayerInputLayout {
    /// Whether a mouse does anything.
    public var usesMouse: Bool {
        device == .keyboard && sources.values.contains { $0.contains { MouseSource(number: $0) != nil } }
    }

    /// Whether moving the mouse plays, so that the pointer has to stay away.
    public var usesMouseMotion: Bool {
        device == .keyboard && sources.values.contains { $0.contains { MouseSource(number: $0)?.isMotion == true } }
    }
}
