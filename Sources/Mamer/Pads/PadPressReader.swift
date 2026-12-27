import Foundation

/// An input pushed on some kind of pad.
struct PadPress: Hashable, Sendable {
    let kind: PadKind
    let input: PadInput

    /// Decides between presses that begin at the same moment.
    fileprivate static let order: [PadPress] = PadFamily.allCases.flatMap { family in
        PadControl.allCases.map { PadPress(family: family, control: $0) }
    }
}

extension PadPress {
    init(family: PadFamily, control: PadControl) {
        self.init(kind: .gamepad(family), input: .control(control))
    }

    /// The gamepad control pushed; nil on other devices.
    var control: PadControl? { input.padControl }
}

/// Picks single presses out of a stream of pad states. As in OpenEmu, one
/// press is read at a time: until it is let go, everything else is
/// ignored, and what was ignored must be let go before it can count.
struct PadPressReader {
    private var reading: PadPress?
    private var held: Set<PadPress> = []

    /// The press that has just begun, if one has.
    mutating func read(_ state: PadState) -> PadPress? {
        let down = state.presses
        let previouslyHeld = held
        held = down
        if let reading, !down.contains(reading) { self.reading = nil }
        guard reading == nil else { return nil }
        let fresh = down.subtracting(previouslyHeld)
        reading = PadPress.order.first(where: fresh.contains)
            ?? fresh.min { ($0.kind.layoutKey, $0.input.rawValue) < ($1.kind.layoutKey, $1.input.rawValue) }
        return reading
    }
}
