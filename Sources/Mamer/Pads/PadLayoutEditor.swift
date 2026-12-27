import Foundation

/// Edits one player's layout for one console or game. Assignment follows
/// OpenEmu's rules (see OpenEmu-LICENSE.txt).
struct PadLayoutEditor: Equatable, Sendable {
    let inputs: [ConsoleInput]
    /// What the layout returns to when restored.
    private let inherited: PadBindings
    private(set) var bindings: PadBindings

    init(inputs: [ConsoleInput], inherited: PadBindings, bindings: PadBindings) {
        self.inputs = inputs
        self.inherited = inherited
        self.bindings = bindings
    }

    func controls(for input: ConsoleInput) -> [PadInput] {
        bindings[input.id] ?? []
    }

    func isChanged(_ input: ConsoleInput) -> Bool {
        bindings[input.id] != inherited[input.id]
    }

    /// Inputs a movement of the device works.
    func inputs(workedBy control: PadInput) -> [ConsoleInput] {
        inputs.filter { controls(for: $0).contains { $0.overlaps(control) } }
    }

    /// Makes `control` alone work `input`, taking it from whatever it
    /// worked before. One push fills in the rest of a d-pad or stick: the
    /// pad's d-pad sets all four directions, a stick (or a wheel's axis)
    /// the pushed direction and its opposite. Returns every input that was
    /// set.
    @discardableResult
    mutating func assign(_ control: PadInput, to input: ConsoleInput) -> [ConsoleInput] {
        let pairs = assignments(of: control, to: input)
        for (control, _) in pairs { release(control) }
        for (control, input) in pairs { bindings[input.id] = [control] }
        return pairs.map(\.1)
    }

    /// Makes `control` work `input` besides what already does.
    mutating func add(_ control: PadInput, to input: ConsoleInput) {
        guard !controls(for: input).contains(control) else { return }
        release(control)
        bindings[input.id, default: []].append(control)
    }

    mutating func clear(_ input: ConsoleInput) {
        bindings[input.id] = []
    }

    mutating func restore() {
        bindings = inherited
    }

    private mutating func release(_ control: PadInput) {
        for input in inputs(workedBy: control) {
            bindings[input.id]?.removeAll { $0.overlaps(control) }
        }
    }

    private func assignments(of control: PadInput, to input: ConsoleInput) -> [(PadInput, ConsoleInput)] {
        guard let target = input.direction, let group = input.groupID else { return [(control, input)] }
        func sibling(_ direction: ControlDirection) -> ConsoleInput? {
            inputs.first { $0.groupID == group && $0.direction == direction }
        }
        let cross = ControlDirection.allCases.compactMap { direction in
            control.crossInput(direction).flatMap { control in sibling(direction).map { (control, $0) } }
        }
        guard cross.isEmpty else { return cross }
        let opposite = control.opposite.flatMap { control in sibling(target.opposite).map { (control, $0) } }
        return [(control, input)] + [opposite].compactMap { $0 }
    }
}
