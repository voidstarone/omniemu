import Foundation

/// Wii Remotes as ordinary controllers, for emulators that read pads
/// through SDL. SDL's own driver for them (SDL_hidapi_wii.c, 3.4.22) makes
/// each a gamepad, with the Nunchuk or Classic Controller plugged into it.
/// Apple's Game Controller framework does not know them, so presses are
/// read through SDL too, where inputs have numbers; for the emulators the
/// numbers are turned into the gamepad controls SDL maps them to.
enum SDLWiiRemote {
    static let vendorID = 0x057e
    /// The first Wii Remote, and the later one with MotionPlus built in,
    /// whose number the Wii U Pro Controller shares.
    static let productIDs: Set<Int> = [0x0306, 0x0330]

    static func isRemote(vendorID: Int, productID: Int) -> Bool {
        vendorID == self.vendorID && productIDs.contains(productID)
    }

    // MARK: - SDL's driver

    /// Turns the driver on. SDL leaves it off by default; DuckStation and
    /// PCSX2 turn it on themselves.
    static let hint = "SDL_JOYSTICK_HIDAPI_WII"

    /// The environment with the driver on, if there is a remote for it. It
    /// does not work with the DolphinBar, which it would keep asking about
    /// remotes that are not there.
    static func environment(
        base: [String: String], finder: WiiRemoteFinder
    ) -> [String: String] {
        guard base[hint] == nil else { return base }
        let remotes = finder.attached()
        guard !remotes.isEmpty, remotes.allSatisfy(\.isBluetooth) else { return base }
        return base.merging([hint: "1"]) { $1 }
    }

    // MARK: - Inputs

    /// SDL's number for each control: buttons go by `SDL_GamepadButton`,
    /// axes by `SDL_GamepadAxis`.
    private static let controls: [PadControl: JoystickInput] = [
        .south: .button(0), .east: .button(1), .west: .button(2), .north: .button(3),
        .select: .button(4), .start: .button(6),
        .leftStickPress: .button(7), .rightStickPress: .button(8),
        .leftShoulder: .button(9), .rightShoulder: .button(10),
        .leftTrigger: .axis(4, .full), .rightTrigger: .axis(5, .full),
        .dpadUp: .hat(0, .up), .dpadDown: .hat(0, .down), .dpadLeft: .hat(0, .left), .dpadRight: .hat(0, .right),
        .leftStickLeft: .axis(0, .negativeHalf), .leftStickRight: .axis(0, .positiveHalf),
        .leftStickUp: .axis(1, .negativeHalf), .leftStickDown: .axis(1, .positiveHalf),
        .rightStickLeft: .axis(2, .negativeHalf), .rightStickRight: .axis(2, .positiveHalf),
        .rightStickUp: .axis(3, .negativeHalf), .rightStickDown: .axis(3, .positiveHalf),
    ]

    /// What is printed on the remote or Nunchuk, then on the Classic
    /// Controller where SDL gives its button the same number.
    private static let names: [PadControl: String] = [
        .south: "B", .east: "A", .west: "1 / Y", .north: "2 / X", .select: "−", .start: "+",
        .leftStickPress: String(localized: "Left Stick press"), .rightStickPress: String(localized: "Right Stick press"),
        .leftShoulder: "C / L", .rightShoulder: "R", .leftTrigger: "Z / ZL", .rightTrigger: "ZR",
        .dpadUp: String(localized: "D-pad up"), .dpadDown: String(localized: "D-pad down"), .dpadLeft: String(localized: "D-pad left"), .dpadRight: String(localized: "D-pad right"),
        .leftStickUp: String(localized: "Stick up"), .leftStickDown: String(localized: "Stick down"),
        .leftStickLeft: String(localized: "Stick left"), .leftStickRight: String(localized: "Stick right"),
        .rightStickUp: String(localized: "Right Stick up"), .rightStickDown: String(localized: "Right Stick down"),
        .rightStickLeft: String(localized: "Right Stick left"), .rightStickRight: String(localized: "Right Stick right"),
    ]

    private static let numbered = Dictionary(uniqueKeysWithValues: controls.map { ($1, $0) })

    static let profiles: [JoystickModel: JoystickProfile] = {
        let profile = JoystickProfile(
            controls: controls,
            names: names.reduce(into: [:]) { names, entry in controls[entry.key].map { names[$0] = entry.value } },
            // Home, and the remote's own buttons while it holds a Classic
            // Controller: a gamepad has none of these.
            unusable: Set(([5] + Array(15...25)).map(JoystickInput.button))
        )
        return productIDs.reduce(into: [:]) { $0[JoystickModel(vendorID: vendorID, productID: $1)] = profile }
    }()

    /// A layout as emulators need it, in gamepad controls.
    static func gamepadBindings(_ bindings: PadBindings) -> PadBindings {
        bindings.mapValues { inputs in
            inputs.compactMap { input in
                guard case .joystick(let joystick) = input else { return input }
                return numbered[joystick].map(PadInput.control)
            }
        }
    }
}

extension ConnectedPad {
    /// A Wii Remote or Wii U Pro Controller read by SDL's driver.
    var isWiiRemote: Bool { isGamepad && SDLWiiRemote.isRemote(vendorID: vendorID, productID: productID) }
}

extension PadReference {
    var isWiiRemote: Bool { SDLWiiRemote.isRemote(vendorID: vendorID, productID: productID) }
}
