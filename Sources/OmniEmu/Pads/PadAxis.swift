import Foundation

/// An analog axis of a gamepad. A stick axis rests in the middle and a
/// `PadControl` is one half of it; a trigger rests at the start and is one
/// control on its own.
enum PadAxis: CaseIterable, Sendable {
    case leftX, leftY, rightX, rightY
    case leftTrigger, rightTrigger

    enum Half: Sendable {
        /// Left or up.
        case negative
        /// Right or down.
        case positive
    }

    var isTrigger: Bool { self == .leftTrigger || self == .rightTrigger }
}

extension PadControl {
    /// The axis this control moves, and the half it is; triggers count as
    /// positive. Nil for buttons and the d-pad, which are on or off.
    var analog: (axis: PadAxis, half: PadAxis.Half)? {
        switch self {
        case .leftStickLeft: return (.leftX, .negative)
        case .leftStickRight: return (.leftX, .positive)
        case .leftStickUp: return (.leftY, .negative)
        case .leftStickDown: return (.leftY, .positive)
        case .rightStickLeft: return (.rightX, .negative)
        case .rightStickRight: return (.rightX, .positive)
        case .rightStickUp: return (.rightY, .negative)
        case .rightStickDown: return (.rightY, .positive)
        case .leftTrigger: return (.leftTrigger, .positive)
        case .rightTrigger: return (.rightTrigger, .positive)
        default: return nil
        }
    }
}

/// An analog axis of any device: one of a gamepad's, a joystick's by its
/// SDL number, or a direction of the mouse. The mouse's tells how far it
/// moved, the others where they are.
enum AnalogAxis: Hashable, Sendable {
    case pad(PadAxis)
    case joystick(Int)
    case mouse(MouseAxis)
}

extension PadInput {
    /// The axis this input is a half of. Nil for buttons, and for a pedal,
    /// which is a whole axis and has no other half.
    var analog: (axis: AnalogAxis, half: PadAxis.Half)? {
        switch self {
        case .control(let control): return control.analog.map { (.pad($0.axis), $0.half) }
        case .joystick(.axis(let axis, .negativeHalf)): return (.joystick(axis), .negative)
        case .joystick(.axis(let axis, .positiveHalf)): return (.joystick(axis), .positive)
        case .joystick: return nil
        case .mouse(.motion(let axis, let half)): return (.mouse(axis), half)
        case .mouse, .key: return nil
        }
    }
}

/// What turns a console input that goes two ways, such as a steering wheel,
/// a paddle or one axis of a trackball: whole axes, for emulators that take
/// an axis in one piece, and the inputs left over.
struct TwoWayBinding: Equatable, Sendable {
    struct Axis: Equatable, Sendable {
        let axis: AnalogAxis
        /// The axis's negative half works the increasing direction.
        let isReversed: Bool
    }

    /// Axes with one half on each direction.
    var axes: [Axis] = []
    var decrease: [PadInput] = []
    var increase: [PadInput] = []

    init(decrease: [PadInput], increase: [PadInput]) {
        self.increase = increase
        for input in decrease {
            guard let analog = input.analog,
                  let other = self.increase.firstIndex(where: {
                      $0.analog.map { $0.axis == analog.axis && $0.half != analog.half } == true
                  }) else {
                self.decrease.append(input)
                continue
            }
            self.increase.remove(at: other)
            axes.append(Axis(axis: analog.axis, isReversed: analog.half == .positive))
        }
    }
}
