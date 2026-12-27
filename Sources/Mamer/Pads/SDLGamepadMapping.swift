import Foundation

/// Where a gamepad's controls are among the numbered inputs SDL gives it as
/// a plain joystick, read from SDL's mapping
/// ("guid,name,a:b0,leftx:a0,lefttrigger:a4,dpup:h0.1,").
struct SDLGamepadMapping: Equatable, Sendable {
    enum Input: Equatable, Sendable {
        case button(Int)
        case hat(Int, ControlDirection)
        case axis(Int, isReversed: Bool)
    }

    private let fields: [String: Input]

    init(_ text: String) {
        fields = text.split(separator: ",").dropFirst(2).reduce(into: [:]) { result, field in
            let parts = field.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return }
            result[String(parts[0])] = Self.input(String(parts[1]))
        }
    }

    func input(for axis: PadAxis) -> Input? {
        switch axis {
        case .leftX: return fields["leftx"]
        case .leftY: return fields["lefty"]
        case .rightX: return fields["rightx"]
        case .rightY: return fields["righty"]
        case .leftTrigger: return fields["lefttrigger"]
        case .rightTrigger: return fields["righttrigger"]
        }
    }

    /// Where a button or d-pad direction is; nil for sticks and triggers.
    func input(for control: PadControl) -> Input? {
        Self.names[control].flatMap { fields[$0] }
    }

    private static let names: [PadControl: String] = [
        .south: "a", .east: "b", .west: "x", .north: "y",
        .leftShoulder: "leftshoulder", .rightShoulder: "rightshoulder",
        .leftStickPress: "leftstick", .rightStickPress: "rightstick",
        .select: "back", .start: "start",
        .dpadUp: "dpup", .dpadDown: "dpdown", .dpadLeft: "dpleft", .dpadRight: "dpright",
    ]

    /// "b3", "h0.4", "a2" or "a2~". Parts of an axis ("+a2") are left out:
    /// no pad with a whole stick or trigger is described by them.
    private static func input(_ text: String) -> Input? {
        let body = text.dropFirst()
        switch text.first {
        case "b":
            return Int(body).map(Input.button)
        case "a":
            let isReversed = body.hasSuffix("~")
            return Int(isReversed ? body.dropLast() : body).map { .axis($0, isReversed: isReversed) }
        case "h":
            let numbers = body.split(separator: ".").compactMap { Int($0) }
            let directions: [Int: ControlDirection] = [1: .up, 2: .right, 4: .down, 8: .left]
            guard numbers.count == 2, let direction = directions[numbers[1]] else { return nil }
            return .hat(numbers[0], direction)
        default:
            return nil
        }
    }
}
