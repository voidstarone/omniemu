import Foundation

/// Light guns as PlayStation Move controllers, the way RPCS3 fakes them
/// from pads: the first Move is the console's last pad, its left stick
/// spans the picture, and R2 is the trigger.
///
/// RPCS3 also makes Moves of light guns directly, by way of mice, but those
/// have three buttons, and Time Crisis: Razing Storm ignores them.
enum MovePad {
    /// The core's pads; Moves take the last ones.
    static let pads = 7
    static let moves = 4
    /// Full tilt is outside the picture, which is how games reload.
    static let edge = 0.99

    static func press(_ guns: [GunState], on pads: inout [JoypadState], analogs: inout [AnalogState]) {
        while pads.count < Self.pads { pads.append(JoypadState()) }
        while analogs.count < Self.pads { analogs.append(AnalogState()) }
        for (index, gun) in guns.prefix(moves).enumerated() {
            let port = Self.pads - 1 - index
            pads[port] = buttons(of: gun)
            analogs[port] = AnalogState()
            analogs[port].left = stick(of: gun)
        }
    }

    /// Square and Triangle go by the player's names for left and up on the
    /// d-pad, which a Move lacks. RetroPad places are PlayStation's.
    static func buttons(of gun: GunState) -> JoypadState {
        var pad = JoypadState()
        pad[.r2] = gun.trigger || gun.offscreenShot
        pad[.r] = gun.auxiliaryA
        pad[.b] = gun.auxiliaryB
        pad[.a] = gun.auxiliaryC
        pad[.y] = gun.pad[.left]
        pad[.x] = gun.pad[.up]
        pad[.start] = gun.start
        pad[.select] = gun.pad[.select]
        return pad
    }

    static func stick(of gun: GunState) -> SIMD2<Float> {
        guard !gun.offscreenShot, abs(gun.x) <= 1, abs(gun.y) <= 1 else { return SIMD2(-1, 0) }
        let x = min(max(gun.x, -edge), edge)
        let y = min(max(gun.y, -edge), edge)
        // The core stretches diagonals, as the sticks of real pads do not
        // reach the corners; take that back.
        let angle = atan2(y, x)
        let stretch = 1 + pow(sin(2 * angle), 2) / 4
        let length = min(hypot(x, y) / stretch, 1)
        return SIMD2(Float(length * cos(angle)), Float(-length * sin(angle)))
    }
}
