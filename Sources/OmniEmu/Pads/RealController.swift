import Foundation
import PlayerControl

/// A console's real controller that its emulator reads by itself, whole:
/// a player who has one needs no pad to stand in for it, and there is
/// nothing to rebind.
struct RealController: Equatable, Sendable {
    /// What is saved as the player's choice. It names no device: which one
    /// the player gets is up to the emulator.
    let reference: PadReference
    /// Shown in place of the inputs.
    let note: String

    static let wiiRemote = RealController(
        reference: PadReference(
            vendorID: SDLWiiRemote.vendorID, productID: 0, serial: nil,
            family: .standard, name: "Real Wii Remote", joystickOnly: true
        ),
        note: String(localized: """
        A real Wii Remote works the game by itself, with whatever is plugged into it. There is nothing to set here.

        If several players have one, the first remote to connect goes to the lowest player number. Its lights show which.

        Pointing needs a sensor bar.
        """)
    )
}

/// How to connect a controller the system's own settings cannot.
struct PairingHelp: Equatable, Sendable {
    let menuTitle: String
    let title: String
    let steps: String
    let linkTitle: String
    let link: URL

    /// macOS asks for a Wii Remote's PIN as text, which it is not (see
    /// OpenEmu issue 4612). WiimotePair, by Dolphin's makers, answers with
    /// the right one.
    static let wiiRemote = PairingHelp(
        menuTitle: String(localized: "Add a Wiimote…"),
        title: String(localized: "Connect a Wii Remote"),
        steps: String(localized: """
        System Settings cannot pair a Wii Remote by itself. The free app WiimotePair can:

        1. Open WiimotePair. Press the red SYNC button under the remote's battery cover once; do not hold it.
        2. As soon as the remote is paired, open Bluetooth settings and click Connect next to it. This can take several tries.
        3. From then on, press any button on the remote to connect it.

        Remotes from other makers often cannot be paired. For Wii games in Dolphin, a Mayflash DolphinBar in mode 4 also works, without pairing.
        """),
        linkTitle: String(localized: "Get WiimotePair"),
        link: URL(string: "https://github.com/dolphin-emu/WiimotePair")!
    )
}

extension PadReference {
    /// What to call it on screen. `name` is saved with the player's choice,
    /// so the names OmniEmu gives stay English there.
    var title: String {
        if isMouse { return String(localized: "Mouse or Trackball") }
        if keyboardID == .builtIn { return ComputerKeyboard.builtIn.title }
        if keyboardID != nil { return name }
        if isKeyboard { return String(localized: "Keyboard and Mouse") }
        if self == RealController.wiiRemote.reference { return String(localized: "Real Wii Remote") }
        return name
    }
}
