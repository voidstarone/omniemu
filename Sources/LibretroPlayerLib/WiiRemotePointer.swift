/// Light guns as Wii Remotes held upright, the way Dolphin's libretro core
/// reads them: aim from libretro's pointer, buttons from the pad.
public enum WiiRemotePointer {
    /// How much of the pointer's range covers the screen. The rest is there
    /// to point past its edges; OmniEmu sets the core's angles to match.
    static let screenShare = 0.19

    /// Holds down on each player's pad what their gun's buttons do. Every
    /// player has a pad of their own, beside which the gun may lie.
    public static func press(_ guns: [GunState], on pads: inout [JoypadState]) {
        while pads.count < guns.count { pads.append(JoypadState()) }
        for (index, gun) in guns.enumerated() {
            pads[index] = pads[index].union(buttons(of: gun))
        }
    }

    /// The core's buttons for the upright remote: RetroPad A and B are the
    /// remote's own, X and Y its 1 and 2, Start its plus and Select its minus.
    static func buttons(of gun: GunState) -> JoypadState {
        var pad = gun.pad
        pad[.b] = gun.trigger || gun.offscreenShot
        pad[.a] = gun.auxiliaryA
        pad[.x] = gun.auxiliaryB
        pad[.y] = gun.auxiliaryC
        pad[.start] = gun.start
        return pad
    }
}
