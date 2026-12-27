import Foundation

/// A console controller's inputs in the order and groups a rebind list
/// shows them: directions under a headline each, then the buttons.
struct ControlList: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        let input: ConsoleInput
        let label: String
    }

    struct Group: Equatable, Sendable {
        let headline: String?
        let rows: [Row]
    }

    let groups: [Group]

    var inputs: [ConsoleInput] { groups.flatMap(\.rows).map(\.input) }

    init(inputs: [ConsoleInput]) {
        let groupIDs = inputs.compactMap(\.groupID).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
        let directional = groupIDs.map { id in
            let members = inputs.filter { $0.groupID == id }
            return Group(
                headline: members.lazy.compactMap(\.groupLabel).first,
                rows: members.map { Row(input: $0, label: $0.memberLabel ?? $0.label) }
            )
        }
        let buttons = inputs.filter { $0.groupID == nil }
        let plain = ButtonKind.allCases.map { kind in
            Group(headline: nil, rows: buttons.filter { ButtonKind($0) == kind }.map { Row(input: $0, label: $0.label) })
        }
        groups = (directional + plain).filter { !$0.rows.isEmpty }
    }

    /// The input after the last of `assigned`; nil at the end of the list.
    func input(after assigned: [ConsoleInput]) -> ConsoleInput? {
        let inputs = inputs
        guard let last = inputs.lastIndex(where: assigned.contains), last + 1 < inputs.count else { return nil }
        return inputs[last + 1]
    }

    /// In list order.
    private enum ButtonKind: CaseIterable {
        case pedal, face, shoulder, gear, menu

        private static let menuButtons: Set<String> = [
            "button_select", "button_start", "button_coin", "button_mode", "button_run", "button_pause",
        ]

        init(_ input: ConsoleInput) {
            if input.id.hasPrefix("shoulder_") || input.id.hasPrefix("trigger_") {
                self = .shoulder
            } else if input.id.hasPrefix("pedal_") {
                self = .pedal
            } else if input.id.hasPrefix("gear_") {
                self = .gear
            } else {
                self = Self.menuButtons.contains(input.id) ? .menu : .face
            }
        }
    }
}
