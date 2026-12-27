/// The NES Zapper's switch closes for a moment halfway through a pull and
/// opens again, and games shoot when it opens. Passing on how long the
/// player holds the trigger would delay the shot until they let go.
public struct ZapperTrigger: Sendable {
    /// Long enough for games that look at the trigger every other frame.
    static let closedFrames = 3

    private var wasPulled = false
    private var framesLeft = 0

    public init() {}

    /// The gun as a Zapper reports it; call once per frame.
    public mutating func apply(to gun: GunState) -> GunState {
        let isPulled = gun.trigger || gun.offscreenShot
        if isPulled, !wasPulled { framesLeft = Self.closedFrames }
        wasPulled = isPulled

        let isClosed = framesLeft > 0
        var zapper = gun
        zapper.trigger = isClosed && gun.trigger
        zapper.offscreenShot = isClosed && gun.offscreenShot
        framesLeft = max(framesLeft - 1, 0)
        return zapper
    }
}
