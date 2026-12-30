/// Which buttons of a player's gun do what, by the button numbers of the
/// virtual gun stick (counted from 0).
public struct GunButtonLayout: Equatable, Sendable {
    /// What a gun can be asked to do. Raw values are the command line's.
    public enum Action: String, CaseIterable, Sendable {
        case trigger, offscreen, a, b, c, start, select, up, down, left, right
    }

    /// One bit per button.
    private var masks: [Action: UInt16]

    /// Trigger, side button, magazine, front barrel, rear barrel, aux key,
    /// then the d-pad.
    public static let standard = GunButtonLayout(masks: [
        .trigger: 1 << 0, .a: 1 << 1, .offscreen: 1 << 2, .start: 1 << 3, .b: 1 << 4, .select: 1 << 5,
        .up: 1 << 8, .down: 1 << 9, .right: 1 << 10, .left: 1 << 11,
    ])

    /// This layout with other buttons for some actions. The buttons they
    /// take no longer do what they did, unless that was changed as well.
    public func replacing(_ changes: [Action: [Int]]) -> GunButtonLayout {
        let own = changes.mapValues { $0.reduce(UInt16(0)) { $0 | (0..<16 ~= $1 ? 1 << $1 : 0) } }
        let taken = own.values.reduce(0, |)
        return GunButtonLayout(masks: masks.mapValues { $0 & ~taken }.merging(own) { _, own in own })
    }

    /// - Parameter held: one bit per button, as `masks`.
    func isActive(_ action: Action, held: UInt16) -> Bool {
        masks[action, default: 0] & held != 0
    }

    /// By gun slot; what cannot be read is left out. See `GunButtonsText`.
    public static func layouts(from texts: [String]) -> [Int: GunButtonLayout] {
        texts.compactMap(parse).reduce(into: [Int: [Action: [Int]]]()) {
            $0[$1.gun, default: [:]][$1.action] = $1.buttons
        }.mapValues(standard.replacing)
    }

    static func parse(_ text: String) -> (gun: Int, action: Action, buttons: [Int])? {
        let sides = text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard sides.count == 2 else { return nil }
        let target = sides[0].split(separator: ":", maxSplits: 1)
        let numbers = sides[1].split(separator: ",")
        let buttons = numbers.compactMap { Int($0) }
        guard target.count == 2, let gun = Int(target[0]), let action = Action(rawValue: String(target[1])),
              buttons.count == numbers.count else { return nil }
        return (gun, action, buttons)
    }
}
