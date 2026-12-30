/// What a gun does to the coin slots drawn on a cabinet: a shot at one drops in
/// a coin.
public struct CoinButton: Equatable, Sendable {
    private var wasFiring = false
    private var isHeld = false

    public init() {}

    /// Which slot this shot is a coin for, if any. The game gets nothing of a
    /// shot at a slot, however long the trigger is held or wherever the gun
    /// then goes. `places` are where the slots are in the view, as `gun`'s aim.
    public mutating func slot(shotBy gun: inout GunState, at places: [PicturePlacement]) -> Int? {
        let aimed = places.firstIndex { $0.contains(gun) }
        let isNew = gun.trigger && !wasFiring && aimed != nil
        wasFiring = gun.trigger
        isHeld = gun.trigger && (isHeld || isNew)
        if isHeld { gun.trigger = false }
        return isNew ? aimed : nil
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
