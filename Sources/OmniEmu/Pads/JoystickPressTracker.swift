import Foundation

/// What one joystick is doing, as `pad-lister --watch` reports it.
struct JoystickReading: Codable, Equatable, Sendable {
    struct Axis: Codable, Equatable, Sendable {
        /// Where the axis was when the device first reported it.
        var rest: Int
        var value: Int
    }

    var vendorID: Int
    var productID: Int
    /// Nil where the device has not reported the axis yet.
    var axes: [Axis?]
    var buttons: [Bool]
    /// `SDL_HAT_` bits.
    var hats: [Int]

    /// One line of the helper's output; nil when it is something else.
    static func list(fromLine line: String) -> [JoystickReading]? {
        try? JSONDecoder().decode([JoystickReading].self, from: Data(line.utf8))
    }

    var model: JoystickModel { JoystickModel(vendorID: vendorID, productID: productID) }
}

/// Tells which inputs of wheels and joysticks count as pushed. An axis at
/// rest near an end is a pedal or slider and counts as one whole input; one
/// that rests anywhere else has a direction either way.
struct JoystickPressTracker {
    private enum Tuning {
        static let axisLimit = 32768.0
        /// Rests beyond this part of the way out are an end.
        static let endRest = 0.75
        /// How far to turn from the centre: about a third of a turn on a
        /// 900 degree wheel, whose whole way would be far too much.
        static let halfAxisPush = 0.25
        /// The same for a pedal, as part of its whole travel.
        static let wholeAxisPush = 0.5
        /// How much of the push must be left to count as still held, so
        /// that a trembling hand is not many presses.
        static let hold = 0.6
    }

    private var held: [JoystickModel: Set<JoystickInput>] = [:]

    /// Held inputs per model, given what every joystick does now.
    mutating func update(with readings: [JoystickReading]) -> [JoystickModel: Set<JoystickInput>] {
        let before = held
        held = readings.reduce(into: [:]) { result, reading in
            result[reading.model, default: []].formUnion(Self.pressed(in: reading, held: before[reading.model] ?? []))
        }
        return held
    }

    private static func pressed(in reading: JoystickReading, held: Set<JoystickInput>) -> Set<JoystickInput> {
        let buttons = reading.buttons.indices.filter { reading.buttons[$0] }.map(JoystickInput.button)
        let bits: [(Int, ControlDirection)] = [(1, .up), (2, .right), (4, .down), (8, .left)]
        let hats = reading.hats.enumerated().flatMap { number, value in
            bits.filter { value & $0.0 != 0 }.map { JoystickInput.hat(number, $0.1) }
        }
        let axes = reading.axes.enumerated().compactMap { number, axis in
            axis.flatMap { push(of: $0) }.flatMap { span, amount, needed -> JoystickInput? in
                let input = JoystickInput.axis(number, span)
                return amount >= needed * (held.contains(input) ? Tuning.hold : 1) ? input : nil
            }
        }
        return Set(buttons + hats + axes).subtracting(JoystickProfile.profile(for: reading.model).unusable)
    }

    /// Which way an axis has moved, how far, and how far makes a push.
    private static func push(of axis: JoystickReading.Axis) -> (span: JoystickInput.AxisSpan, amount: Double, needed: Double) {
        let rest = Double(axis.rest) / Tuning.axisLimit, value = Double(axis.value) / Tuning.axisLimit
        if abs(rest) > Tuning.endRest {
            return (rest < 0 ? .full : .fullInverted, abs(value - rest) / 2, Tuning.wholeAxisPush)
        }
        return (value < rest ? .negativeHalf : .positiveHalf, abs(value - rest), Tuning.halfAxisPush)
    }
}
