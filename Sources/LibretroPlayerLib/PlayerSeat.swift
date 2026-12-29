import CoreGraphics
import PlayerControl

/// Which of a linked cabinet's players sits at this player's screen, and
/// what part of the screen is theirs.
public struct PlayerSeat: Equatable, Sendable {
    /// Counted from 0; nil when one game serves every player.
    let index: Int?
    /// From the left, 1 being the whole width.
    let start: Double
    let width: Double
    /// Where its sound comes from, -1 being all left.
    public let pan: Float

    public static let sole = PlayerSeat(index: nil, start: 0, width: 1, pan: 0)
    public static let left = PlayerSeat(index: 0, start: 0, width: 0.5, pan: -0.7)
    public static let right = PlayerSeat(index: 1, start: 0.5, width: 0.5, pan: 0.7)

    /// This player's among everyone's guns or pads.
    public func own<Device>(of all: [Device]) -> [Device] {
        guard let index else { return all }
        return all.indices.contains(index) ? [all[index]] : []
    }

    public func frame(in screen: CGRect) -> CGRect {
        CGRect(
            x: screen.minX + screen.width * start, y: screen.minY,
            width: screen.width * width, height: screen.height
        )
    }

    /// This seat's part of the window, for a layer drawn there.
    public func layer(contextID: UInt32) -> SharedLayer { SharedLayer(contextID: contextID, start: start, width: width) }

    /// The mouse as a light gun: left button fires, right one reloads. A
    /// click on the other player's part is no shot here.
    public func mouseGun(_ input: HeldInput) -> GunState {
        var gun = aimed(GunState(x: input.aimX, y: input.aimY))
        guard index == nil || abs(gun.x) <= 1 else { return gun }
        gun.trigger = input.mouseButtons.contains(0)
        gun.offscreenShot = input.mouseButtons.contains(1)
        return gun
    }

    /// The gun with its aim measured on this part of the screen instead of
    /// all of it. On the other player's part it points outside.
    public func aimed(_ gun: GunState) -> GunState {
        var gun = gun
        gun.x = ((gun.x + 1) / 2 - start) / width * 2 - 1
        return gun
    }
}
