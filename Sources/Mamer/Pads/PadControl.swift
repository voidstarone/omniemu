import Foundation

/// One input of a standard gamepad, named by position so the same value
/// fits every maker's labels (south is A on Xbox, Cross on PlayStation).
/// Raw values are saved in layouts: do not rename them.
enum PadControl: String, CaseIterable, Codable, Sendable {
    case south, east, west, north
    case leftShoulder, rightShoulder, leftTrigger, rightTrigger
    case leftStickPress, rightStickPress
    case select, start
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case leftStickUp, leftStickDown, leftStickLeft, leftStickRight
    case rightStickUp, rightStickDown, rightStickLeft, rightStickRight
}
