import Foundation

/// Edits one player's layout for one console or game.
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

    func controls(for input: ConsoleInput) -> [PadControl] {
        bindings[input.id] ?? []
    }

    func isChanged(_ input: ConsoleInput) -> Bool {
        bindings[input.id] != inherited[input.id]
    }

    /// Inputs a pad control works.
    func inputs(workedBy control: PadControl) -> [ConsoleInput] {
        inputs.filter { controls(for: $0).contains(control) }
    }

    /// Makes `control` work `input`, alone or besides what already does.
    /// An input that loses its only control this way takes over the
    /// replaced ones, so a rebind swaps instead of leaving a dead button.
    mutating func bind(_ control: PadControl, to input: ConsoleInput, adding: Bool = false) {
        let previous = controls(for: input)
        guard !previous.contains(control) || !adding else { return }
        var freed = adding ? [] : previous.filter { $0 != control }
        for other in inputs where other.id != input.id && controls(for: other).contains(control) {
            let rest = controls(for: other).filter { $0 != control }
            bindings[other.id] = rest.isEmpty ? freed : rest
            if rest.isEmpty { freed = [] }
        }
        bindings[input.id] = adding ? previous + [control] : [control]
    }

    mutating func clear(_ input: ConsoleInput) {
        bindings[input.id] = []
    }

    mutating func restore() {
        bindings = inherited
    }
}
