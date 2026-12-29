/// A button drawn on the cabinet that a player shoots to drop in a coin.
public struct CoinButton: Equatable, Sendable {
    private var wasFiring = false
    private var isHeld = false

    public init() {}

    /// Whether this shot is a coin. The game gets nothing of a shot at the
    /// button, however long the trigger is held or wherever the gun then
    /// goes. `place` is where the button is in the view, as `gun`'s aim.
    public mutating func isShot(by gun: inout GunState, at place: PicturePlacement) -> Bool {
        let isNew = gun.trigger && !wasFiring && place.contains(gun)
        wasFiring = gun.trigger
        isHeld = gun.trigger && (isHeld || isNew)
        if isHeld { gun.trigger = false }
        return isNew
    }
}

extension PicturePlacement {
    /// Whether the gun points into the ellipse that fills the placement.
    func contains(_ gun: GunState) -> Bool {
        let x = (gun.x - center.x) / extent.x
        let y = (gun.y - center.y) / extent.y
        return x * x + y * y <= 1
    }
}
