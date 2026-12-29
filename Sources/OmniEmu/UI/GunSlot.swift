import Foundation

/// Resolves which gun slot (1 or 2) a cursor device occupies. Shared by the
/// cabinet crosshair calibration and the aim-calibration window so both
/// agree on which gun is which.
enum GunSlot {
    /// The player switch read from the gun when it has been classified,
    /// otherwise the first digit in the device name ("OmniEmu Gun N Mouse").
    /// Nil when neither identifies a slot.
    static func slot(player: Int?, name: String) -> Int? {
        if let player {
            return player
        }
        guard let digit = name.first(where: \.isNumber) else { return nil }
        return Int(String(digit))
    }

    static func slot(for cursor: CursorState) -> Int? {
        slot(player: cursor.player, name: cursor.name)
    }
}
