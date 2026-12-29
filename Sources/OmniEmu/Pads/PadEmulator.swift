import Foundation

/// An emulator OmniEmu can hand pad layouts to. The writers next to the
/// emulators' gun code turn the layouts into each one's own format.
/// Supporting another emulator means adding a value here and its writer.
struct PadEmulator: Sendable {
    /// `BackendID` of the emulator.
    let id: String
    /// Consoles whose controllers it can rebind.
    let consoleKeys: Set<String>
    let playerCount: Int
    /// Console controllers (`ConsoleControllerCatalog` keys) it can also
    /// take from a device without a gamepad's layout, such as a wheel.
    var joystickControllerKeys: Set<String> = []
    /// Whether it can take Wii Remotes for gamepads (`SDLWiiRemote`).
    var readsWiiRemotes = false
    /// Real controllers it reads by itself, by the console controller they
    /// are (`ConsoleControllerCatalog` keys).
    var realControllers: [String: RealController] = [:]
    /// By console key: when that console's multitap is plugged in, for
    /// emulators that do not see to it themselves.
    var multitaps: [String: MultitapPolicy] = [:]
    /// What it can do with the Mac's mouse; nil when nothing.
    var mouse: MouseSupport?
    /// Whether it takes layouts for the Mac's keyboard, which then is the
    /// first player's unless someone chose otherwise.
    var readsKeyboard = false
    /// Whether players can swap the console's usual controller for its
    /// others (`ConsoleControllerCatalog.controllerKeys`).
    var takesOtherControllers = true
    /// The inputs (`ConsoleInput` ids) of a console controller that it can
    /// work; nil for all.
    var workingInputs: (@Sendable (_ controllerKey: String) -> Set<String>)?
    /// Changes the emulator's launch environment makes to the inherited
    /// one, where they affect which pads it sees.
    var environment: @Sendable ([String: String]) -> [String: String] = { $0 }
    /// Whether it reads pads through an SDL library, which then decides
    /// what pads there are.
    var usesSDL = true

    struct MouseSupport: Sendable {
        /// Console controllers the mouse can stand in for.
        let controllerKeys: Set<String>
        /// Whether a layout reaches it; else it always works the same way.
        var takesLayouts = true
    }

    static let mame = PadEmulator(
        id: BackendID.mame, consoleKeys: ["arcade"], playerCount: 8,
        joystickControllerKeys: arcadeKnobs.union(["arcade", ConsoleControllerCatalog.arcadeWheelKey]),
        readsWiiRemotes: true,
        mouse: MouseSupport(controllerKeys: arcadeKnobs)
    )
    private static let arcadeKnobs: Set<String> = [
        ConsoleControllerCatalog.arcadeSpinnerKey, ConsoleControllerCatalog.arcadeTrackballKey,
    ]
    static let duckStation = PadEmulator(
        id: BackendID.duckStation, consoleKeys: ["psx"], playerCount: 8,
        joystickControllerKeys: ["psx", ConsoleControllerCatalog.digitalPlayStationKey, ConsoleControllerCatalog.neGconKey],
        readsWiiRemotes: true,
        multitaps: ["psx": .whenSupported]
    )
    static let pcsx2 = PadEmulator(
        id: BackendID.pcsx2, consoleKeys: ["ps2"], playerCount: 8,
        joystickControllerKeys: ["ps2", ConsoleControllerCatalog.drivingForceKey, ConsoleControllerCatalog.drivingForceProKey],
        readsWiiRemotes: true,
        multitaps: ["ps2": .whenNeeded],
        environment: { PCSX2GunConfigWriter.launchEnvironment(base: $0) }
    )
    /// Its pad handler knows gamepads only; its wheel takes any joystick.
    /// A PlayStation 3 takes seven controllers.
    static let rpcs3 = PadEmulator(
        id: BackendID.rpcs3, consoleKeys: ["ps3"], playerCount: 7,
        joystickControllerKeys: [ConsoleControllerCatalog.logitechG27Key],
        readsWiiRemotes: true
    )

    /// Its SDL must leave Wii Remotes alone: Dolphin talks to them itself.
    static let dolphin = PadEmulator(
        id: BackendID.dolphin, consoleKeys: ["gamecube", "wii"], playerCount: 4,
        realControllers: [
            "wii", ConsoleControllerCatalog.sidewaysWiiRemoteKey, ConsoleControllerCatalog.wiiRemoteKey,
            ConsoleControllerCatalog.classicWiiKey,
        ].reduce(into: [:]) { $0[$1] = .wiiRemote }
    )
    static let retroArch = PadEmulator(
        id: BackendID.retroArch,
        consoleKeys: ["sms", "a2600", "a5200", "a7800"],
        playerCount: 2,
        // Which way it turns and what fires is up to the core.
        mouse: MouseSupport(
            controllerKeys: [ConsoleControllerCatalog.atariPaddleKey, ConsoleControllerCatalog.atariDrivingKey],
            takesLayouts: false
        ),
        usesSDL: false
    )
    /// Some of these took more, but RetroArch's macOS pad driver has room
    /// for four pads (MAX_MFI_CONTROLLERS in mfi_joypad.m). The NES cores
    /// know which games take four; the PC Engine ones always do.
    static let retroArchFourPlayers = PadEmulator(
        id: BackendID.retroArch,
        consoleKeys: ["n64", "nes", "snes", "genesis", "segacd", "saturn", "pce", "pcenginecd"],
        playerCount: 4,
        multitaps: ["snes": .whenNeeded, "saturn": .whenNeeded, "genesis": .onRequest, "segacd": .onRequest],
        usesSDL: false
    )
    static let retroArchHandhelds = PadEmulator(
        id: BackendID.retroArch, consoleKeys: ["gb", "gbc", "gba", "gamegear", "lynx", "ngp", "ngpc"],
        playerCount: 1, usesSDL: false
    )

    /// The built-in player, for every console it runs.
    private static func builtIn(
        _ consoleKeys: Set<String>, playerCount: Int, takesOtherControllers: Bool = false, readsKeyboard: Bool = true,
        multitaps: [String: MultitapPolicy] = [:]
    ) -> PadEmulator {
        PadEmulator(
            id: BackendID.libretro, consoleKeys: consoleKeys, playerCount: playerCount,
            multitaps: multitaps, readsKeyboard: readsKeyboard, takesOtherControllers: takesOtherControllers,
            workingInputs: { Set(LibretroPadLayouts.targets(forControllerKey: $0).keys) }, usesSDL: false
        )
    }
    static let builtInTwoPlayers = builtIn(
        ["sms", "a2600", "a7800", "sg1000", "neogeo"], playerCount: 2
    )
    /// The NES core knows which games take the adapter for four.
    static let builtInFourPlayers = builtIn(["nes", "n64", "dreamcast", "gamecube"], playerCount: 4)
    /// The PC Engine's core always has its multitap.
    static let builtInFivePlayers = builtIn(["snes", "pce"], playerCount: 5, multitaps: ["snes": .whenNeeded])
    static let builtInPS3 = builtIn(["ps3"], playerCount: 7)
    /// MAME's core reads eight pads.
    static let builtInEightPlayers = builtIn(
        ["psx", "ps2", "genesis", "segacd", "arcade"], playerCount: 8,
        multitaps: ["psx": .whenNeeded, "ps2": .whenNeeded, "genesis": .onRequest, "segacd": .onRequest]
    )
    static let builtInSaturn = builtIn(["saturn"], playerCount: 12, multitaps: ["saturn": .whenNeeded])
    static let builtInWii = builtIn(["wii"], playerCount: 4, takesOtherControllers: true)
    /// The game port took two pads. The keyboard is the computer's own.
    static let builtInDOS = builtIn(["dos"], playerCount: 2, readsKeyboard: false)
    static let builtInHandhelds = builtIn(["gb", "gbc", "gba", "gamegear", "ngp", "ngpc", "psp"], playerCount: 1)

    static let all = [
        mame, duckStation, pcsx2, rpcs3, dolphin, retroArch, retroArchFourPlayers, retroArchHandhelds,
        builtInTwoPlayers, builtInFourPlayers, builtInFivePlayers, builtInPS3, builtInEightPlayers, builtInSaturn, builtInWii, builtInDOS, builtInHandhelds,
    ]

    /// Whether a device can stand in for one of its console controllers.
    func takes(_ pad: PadReference, asController key: String) -> Bool {
        if pad.isWiiRemote { return readsWiiRemotes }
        if pad.isMouse { return mouse?.controllerKeys.contains(key) == true }
        if pad.isKeyboard { return readsKeyboard }
        return !pad.isJoystick || joystickControllerKeys.contains(key)
    }

    /// Whether what a device's inputs do can be changed.
    func takesLayouts(for pad: PadReference) -> Bool {
        !pad.isMouse || mouse?.takesLayouts == true
    }

    /// The inputs of a console controller that can be bound for it.
    func inputs(ofController key: String) -> [ConsoleInput] {
        let inputs = ConsoleInputCatalog.inputs(forConsoleKey: key)
        guard let working = workingInputs?(key) else { return inputs }
        return inputs.filter { working.contains($0.id) }
    }

    /// How to connect Wii Remotes, where they are of use.
    var pairingHelp: PairingHelp? {
        readsWiiRemotes || realControllers.values.contains(.wiiRemote) ? .wiiRemote : nil
    }

    /// The emulator behind a game's launch, when it takes layouts for the
    /// game's console.
    static func emulator(id: String, consoleKey: String) -> PadEmulator? {
        all.first { $0.id == id && $0.consoleKeys.contains(consoleKey) }
    }
}
