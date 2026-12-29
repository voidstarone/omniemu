import Foundation

/// Bullet tracking for one gun. Pure state machine: the session owns one
/// per gun and asks it what feedback each output edge should express.
/// Extracted from RecoilSession so the ammo rules are testable and change
/// in one place.
struct AmmoTracker {
    enum Feedback: Equatable {
        /// A shot was fired and `bullets` remain.
        case shot(bullets: Int)
        /// The trigger was pulled with an empty clip.
        case emptyClip
        /// A reload began, or an ammo output reported zero.
        case reloadStarted
        /// A reload finished: back to a full clip.
        case reloadFinished
    }

    var bullets = RecoilDefaults.clipSize
    private(set) var ammoDriven = false

    /// Rising recoil edge. Nil when an ammo output already drives the gun.
    mutating func recoilRising() -> Feedback? {
        guard !ammoDriven else { return nil }
        if bullets > 1 {
            bullets -= 1
            return .shot(bullets: bullets)
        }
        bullets = 0
        return .emptyClip
    }

    /// Games with an ammo output: its value drives recoil + display.
    mutating func ammo(count: Int) -> Feedback {
        ammoDriven = true
        bullets = min(max(count, 0), 255)
        return bullets >= 1 ? .shot(bullets: bullets) : .reloadStarted
    }

    /// Reload output high: reload state. Falling edge: reload done.
    mutating func reload(prompting: Bool) -> Feedback {
        if prompting {
            bullets = 0
            return .reloadStarted
        }
        bullets = RecoilDefaults.clipSize
        return .reloadFinished
    }
}
