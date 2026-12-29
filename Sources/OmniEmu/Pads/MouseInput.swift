import Foundation

/// An input of the Mac's pointer: a mouse, a trackpad, or a spinner or
/// trackball, which macOS takes for a mouse. It reports how far it moved,
/// never where it is.
///
/// Emulators see one pointer however many such devices there are, so they
/// are one device here too.
enum MouseInput: Hashable, Sendable {
    /// Moving left or up is the negative half.
    case motion(MouseAxis, PadAxis.Half)
    /// Counted from 0: left, right, middle, then any others.
    case button(Int)
}

/// A direction the pointer moves in, there and back.
enum MouseAxis: String, CaseIterable, Sendable {
    case x = "X", y = "Y"
}

/// Raw values are saved in layouts: do not change how they are written.
extension MouseInput: RawRepresentable, Codable {
    private static let buttonPrefix = "mouseButton"

    init?(rawValue: String) {
        if rawValue.hasPrefix(Self.buttonPrefix) {
            let digits = rawValue.dropFirst(Self.buttonPrefix.count)
            guard digits.allSatisfy(\.isNumber), let number = Int(digits), number > 0 else { return nil }
            self = .button(number - 1)
        } else if let motion = Self.motions.first(where: { $0.rawValue == rawValue }) {
            self = motion
        } else {
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .motion(let axis, let half): return "mouse\(axis.rawValue)\(half == .negative ? "-" : "+")"
        case .button(let number): return "\(Self.buttonPrefix)\(number + 1)"
        }
    }

    private static let motions = MouseAxis.allCases.flatMap { [motion($0, .negative), motion($0, .positive)] }
}

extension MouseInput {
    var label: String {
        switch self {
        case .motion(let axis, let half): return Self.direction(axis, half).label(of: String(localized: "Mouse"))
        case .button(0): return String(localized: "Left button")
        case .button(1): return String(localized: "Right button")
        case .button(2): return String(localized: "Middle button")
        case .button(let number): return String(localized: "Mouse button \(number + 1)")
        }
    }

    /// Among keys, where "Left button" could be anything's.
    var labelBesideKeys: String {
        switch self {
        case .button(0): return String(localized: "Left click")
        case .button(1): return String(localized: "Right click")
        case .button(2): return String(localized: "Middle click")
        case .button, .motion: return label
        }
    }

    var opposite: MouseInput? {
        guard case .motion(let axis, let half) = self else { return nil }
        return .motion(axis, half == .negative ? .positive : .negative)
    }

    static func direction(_ axis: MouseAxis, _ half: PadAxis.Half) -> ControlDirection {
        switch (axis, half) {
        case (.x, .negative): return .left
        case (.x, .positive): return .right
        case (.y, .negative): return .up
        case (.y, .positive): return .down
        }
    }

    /// The layout a console controller starts with: what turns or rolls
    /// follows the mouse, and its buttons fire. The rest stays empty.
    static func bindings(for inputs: some Sequence<String>) -> PadBindings {
        inputs.reduce(into: [:]) { result, id in
            result[id] = defaults[id].map { [.mouse($0)] } ?? []
        }
    }

    /// By `ConsoleInput` id.
    private static let defaults: [String: MouseInput] = {
        var defaults: [String: MouseInput] = [
            "button_1": .button(0), "button_2": .button(1), "button_3": .button(2),
            "button_fire": .button(0), "button_paddle": .button(0),
        ]
        for control in ["spinner", "trackball", "paddle", "driving"] {
            for case .motion(let axis, let half) in motions {
                defaults["\(control).\(direction(axis, half).rawValue)"] = .motion(axis, half)
            }
        }
        return defaults
    }()
}

/// Tells what a player meant by moving the mouse: a clear movement one way,
/// not the small ones that come with resting a hand on it.
struct MouseMotionTracker {
    private enum Tuning {
        /// How far, in points.
        static let push = 40.0
        /// How much further one way than the other.
        static let clarity = 2.0
    }

    private var x = 0.0
    private var y = 0.0

    /// - Parameters: how far the mouse has just moved, right and down.
    mutating func move(x deltaX: Double, y deltaY: Double) -> MouseInput? {
        x += deltaX
        y += deltaY
        guard max(abs(x), abs(y)) >= Tuning.push else { return nil }
        if abs(x) >= abs(y) * Tuning.clarity { return .motion(.x, x < 0 ? .negative : .positive) }
        if abs(y) >= abs(x) * Tuning.clarity { return .motion(.y, y < 0 ? .negative : .positive) }
        return nil
    }
}

extension PadReference {
    /// The Mac's pointer. The made-up serial number makes it one device
    /// that only one player can have.
    static let mouse = PadReference(
        vendorID: 0, productID: 0, serial: "mouse", family: .standard, name: "Mouse or Trackball",
        mouseOnly: true
    )
}

extension ConnectedPad {
    static let mouse = ConnectedPad(
        guid: String(repeating: "0", count: 32), name: PadReference.mouse.name, serial: PadReference.mouse.serial,
        type: 0, playerIndex: -1, isGamepad: false, isMouse: true
    )
}

/// Adds the mouse to the pads of emulators that can take one. It comes
/// last, so that it moves none of the others.
struct MousePadFinderImpl: PadFinder {
    let pads: PadFinder

    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] {
        pads.pads(seenBy: emulator, executable: executable) + (emulator.mouse == nil ? [] : [.mouse])
    }
}
