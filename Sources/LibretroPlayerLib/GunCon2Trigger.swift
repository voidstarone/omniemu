/// The GunCon 2 games check their aim with a "calibration shot": one during
/// which the gun loses sight of the screen for a moment. A plain shot does
/// not pass most calibration screens, so shots at the middle of the screen,
/// where the target of those screens is, carry one along.
///
/// It must not come at once. Ninja Assault and Vampire Night first want to
/// see where the shot went, and take blindness at that moment for a miss.
public struct GunCon2Trigger: Sendable {
    /// Two frames are enough for every game tried; the rest is reserve.
    private static let delayStep = 4
    /// Long enough for the console to notice; the core times the rest. Not
    /// as long as the pull, or automatic fire would hold the aim in place.
    static let calibrationFrames = 2
    /// How far from the middle a shot may land and still be one at the target.
    static let targetRadius = 0.25

    let delayFrames: Int
    private var wasPulled = false
    /// Counts from the pull of a shot at the target.
    private var frame: Int?

    /// `player` counts from 0. Every player's delay is another, because Ninja
    /// Assault refuses a second gun that goes blind as long after its shot as
    /// the first did.
    public init(player: Int) {
        delayFrames = Self.delayStep * (player + 1)
    }

    /// Whether to ask for a calibration shot; call once per frame. Keeps
    /// `gun`'s trigger pulled until then, because the core pulls it for the
    /// calibration, and a second pull would be a second shot.
    public mutating func calibrates(_ gun: inout GunState) -> Bool {
        if gun.trigger, !wasPulled {
            frame = max(abs(gun.x), abs(gun.y)) <= Self.targetRadius ? 0 : nil
        }
        wasPulled = gun.trigger
        guard let now = frame else { return false }
        gun.trigger = true
        frame = now + 1 < delayFrames + Self.calibrationFrames ? now + 1 : nil
        return now >= delayFrames
    }
}
