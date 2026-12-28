import Foundation

/// The way a stick or d-pad is pushed.
enum ControlDirection: String, CaseIterable, Sendable {
    case up, down, left, right

    /// "Up", under a headline that names the control.
    var title: String {
        switch self {
        case .up: String(localized: "Up")
        case .down: String(localized: "Down")
        case .left: String(localized: "Left")
        case .right: String(localized: "Right")
        }
    }

    /// "Left Stick up": this direction of the control called `name`.
    func label(of name: String) -> String {
        switch self {
        case .up: String(localized: "\(name) up")
        case .down: String(localized: "\(name) down")
        case .left: String(localized: "\(name) left")
        case .right: String(localized: "\(name) right")
        }
    }

    var opposite: ControlDirection {
        switch self {
        case .up: return .down
        case .down: return .up
        case .left: return .right
        case .right: return .left
        }
    }
}

extension PadControl {
    /// The pad's d-pad or one of its sticks: controls that report
    /// directions rather than being pressed one by one.
    enum DirectionalPart: CaseIterable, Sendable {
        case dpad, leftStick, rightStick

        func control(_ direction: ControlDirection) -> PadControl {
            switch (self, direction) {
            case (.dpad, .up): return .dpadUp
            case (.dpad, .down): return .dpadDown
            case (.dpad, .left): return .dpadLeft
            case (.dpad, .right): return .dpadRight
            case (.leftStick, .up): return .leftStickUp
            case (.leftStick, .down): return .leftStickDown
            case (.leftStick, .left): return .leftStickLeft
            case (.leftStick, .right): return .leftStickRight
            case (.rightStick, .up): return .rightStickUp
            case (.rightStick, .down): return .rightStickDown
            case (.rightStick, .left): return .rightStickLeft
            case (.rightStick, .right): return .rightStickRight
            }
        }
    }

    /// The part and direction this control stands for; nil for buttons.
    var push: (part: DirectionalPart, direction: ControlDirection)? {
        for part in DirectionalPart.allCases {
            if let direction = ControlDirection.allCases.first(where: { part.control($0) == self }) {
                return (part, direction)
            }
        }
        return nil
    }
}

extension ConsoleInput {
    /// What the input's d-pad, stick or C buttons are called in ids, with
    /// the rest of the id: ("stick_left", "up"), ("dpad", "up"). Nil for
    /// single buttons, including ones merely named after a side
    /// ("shoulder_left").
    private var parts: (group: String, member: String)? {
        if let dot = id.lastIndex(of: ".") {
            return (String(id[..<dot]), String(id[id.index(after: dot)...]))
        }
        for group in ["dpad", "button_c"] where id.hasPrefix(group + "_") {
            let member = String(id.dropFirst(group.count + 1))
            if ControlDirection(rawValue: member) != nil { return (group, member) }
        }
        return nil
    }

    /// Shared by the directions (and the click) of one d-pad or stick.
    var groupID: String? { parts?.group }

    var direction: ControlDirection? { parts.flatMap { ControlDirection(rawValue: $0.member) } }

    /// "Up" or "Press", for lists that name the group in a headline.
    var memberLabel: String? {
        guard let parts else { return nil }
        return direction?.title ?? (parts.member == "press" ? String(localized: "Press") : parts.member.capitalized)
    }

    /// "Left Stick" for "Left Stick up".
    var groupLabel: String? {
        switch groupID {
        case nil: nil
        case "dpad": String(localized: "D-pad")
        case "button_c": "C"
        default: stickName
        }
    }
}
