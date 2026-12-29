import PlayerControl

/// Turns the mouse's movement into how far a stick is pushed: the faster it
/// moves, the further.
public struct MouseMotion: Equatable, Sendable {
    private enum Tuning {
        /// Points per frame that push a stick all the way.
        static let fullSpeed: Float = 16
        /// How much of the last frame's speed stays, as a mouse reports
        /// unevenly.
        static let smoothing: Float = 0.5
        /// Below this the mouse has stopped.
        static let rest: Float = 0.02
    }

    private var pending = SIMD2<Float>()
    /// Less than a whole step, kept for the next frame.
    private var rest = SIMD2<Float>()
    /// Whole steps moved in the last frame, for games that have a mouse.
    public private(set) var steps = SIMD2<Int>()
    /// From -1 to 1, right and down being positive.
    public private(set) var push = SIMD2<Float>()

    public init() {}

    /// - Parameters: points moved right and down.
    public mutating func move(x: Double, y: Double) {
        pending += SIMD2(Float(x), Float(y))
    }

    /// What several mice do together.
    static func sum(of motions: some Sequence<MouseMotion>) -> MouseMotion {
        var sum = motions.reduce(into: MouseMotion()) {
            $0.steps &+= $1.steps
            $0.push += $1.push
        }
        sum.push.clamp(lowerBound: SIMD2(repeating: -1), upperBound: SIMD2(repeating: 1))
        return sum
    }

    /// To be called once a frame, before reading `push` or `steps`.
    public mutating func nextFrame() {
        rest += pending
        let whole = rest.rounded(.towardZero)
        steps = SIMD2(Int(whole.x), Int(whole.y))
        rest -= whole
        let speed = (pending / Tuning.fullSpeed).clamped(lowerBound: SIMD2(repeating: -1), upperBound: SIMD2(repeating: 1))
        push = push * Tuning.smoothing + speed * (1 - Tuning.smoothing)
        if abs(push.x) < Tuning.rest { push.x = 0 }
        if abs(push.y) < Tuning.rest { push.y = 0 }
        pending = SIMD2()
    }
}

/// What is held on the keyboard and done with the mouse, by the numbers a
/// keyboard's layout uses.
public struct KeysAndMouse: Equatable, Sendable, InputSourceReading {
    /// How fast the mouse has to move to press a button.
    private static let motionThreshold: Float = 0.2

    public var keys: Set<Int>
    /// The same by keyboard; nil while they are not told apart, and everyone
    /// gets all keys.
    public var keyboards: [KeyboardID: Set<Int>]?
    public var mouseButtons: Set<Int>
    public var motion = MouseMotion()
    /// The same by mouse; nil while they are not told apart, and everyone gets
    /// what any mouse does.
    public private(set) var mice: [MouseID: Mouse]?

    public struct Mouse: Equatable, Sendable {
        var buttons: Set<Int> = []
        var motion = MouseMotion()
    }

    public init(keys: Set<Int> = [], keyboards: [KeyboardID: Set<Int>]? = nil, mouseButtons: Set<Int> = []) {
        self.keys = keys
        self.keyboards = keyboards
        self.mouseButtons = mouseButtons
    }

    /// For games in which the mouse is a light gun.
    public var withoutMouse: KeysAndMouse { KeysAndMouse(keys: keys, keyboards: keyboards) }

    // MARK: - Mice

    /// - Parameter buttons: what is held, for every mouse; nil when they are
    ///   not told apart.
    public mutating func hold(_ buttons: [MouseID: Set<Int>]?) {
        mice = buttons.map { buttons in
            Dictionary(uniqueKeysWithValues: buttons.map { id, held in
                (id, Mouse(buttons: held, motion: mice?[id]?.motion ?? MouseMotion()))
            })
        }
    }

    /// Points moved right and down.
    public mutating func move(_ mouse: MouseID, x: Double, y: Double) { mice?[mouse]?.motion.move(x: x, y: y) }

    /// To be called once a frame, before anything is read.
    public mutating func nextFrame() {
        motion.nextFrame()
        for mouse in (mice ?? [:]).keys { mice?[mouse]?.motion.nextFrame() }
    }

    /// With what one mouse does only.
    public func on(mouse: MouseID) -> KeysAndMouse { withMice { $0 == mouse } }

    /// Without the mice somebody has to themselves.
    public func besides(mice taken: Set<MouseID>) -> KeysAndMouse {
        taken.isEmpty ? self : withMice { !taken.contains($0) }
    }

    private func withMice(_ isIncluded: (MouseID) -> Bool) -> KeysAndMouse {
        guard let mice else { return self }
        let used = mice.filter { isIncluded($0.key) }.values
        var held = self
        held.mouseButtons = used.reduce(into: []) { $0.formUnion($1.buttons) }
        held.motion = MouseMotion.sum(of: used.map(\.motion))
        return held
    }

    // MARK: - Keyboards

    /// With the keys of one keyboard only.
    public func on(_ keyboard: KeyboardID) -> KeysAndMouse { withKeys(ofKeyboards: { $0 == keyboard }) }

    /// Without the keys of the keyboards somebody has to themselves.
    public func besides(_ taken: Set<KeyboardID>) -> KeysAndMouse {
        taken.isEmpty ? self : withKeys(ofKeyboards: { !taken.contains($0) })
    }

    private func withKeys(ofKeyboards isIncluded: (KeyboardID) -> Bool) -> KeysAndMouse {
        guard let keyboards else { return self }
        var held = self
        held.keys = keyboards.reduce(into: []) { if isIncluded($1.key) { $0.formUnion($1.value) } }
        return held
    }

    public func isHeld(_ source: Int) -> Bool {
        value(of: source) > (MouseSource(number: source)?.isMotion == true ? Self.motionThreshold : 0)
    }

    public func value(of source: Int) -> Float {
        switch MouseSource(number: source) {
        case .right: max(motion.push.x, 0)
        case .left: max(-motion.push.x, 0)
        case .down: max(motion.push.y, 0)
        case .up: max(-motion.push.y, 0)
        case .button(let button): mouseButtons.contains(button) ? 1 : 0
        case nil: keys.contains(source) ? 1 : 0
        }
    }
}
