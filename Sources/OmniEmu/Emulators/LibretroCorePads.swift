import Foundation

/// libretro's own gamepad, as `RETRO_DEVICE_ID_JOYPAD_*` numbers its
/// buttons and RetroArch numbers the stick directions after them
/// (input_defines.h). Down and right are the sticks' plus directions.
enum RetroPad: Int, CaseIterable, Sendable {
    case b, y, select, start, up, down, left, right, a, x, l, r, l2, r2, l3, r3
    case leftStickRight, leftStickLeft, leftStickDown, leftStickUp
    case rightStickRight, rightStickLeft, rightStickDown, rightStickUp

    /// Where a real pad's control sits on the RetroPad, which is laid out
    /// like a Super Nintendo pad with sticks.
    init(_ control: PadControl) {
        switch control {
        case .south: self = .b
        case .east: self = .a
        case .west: self = .y
        case .north: self = .x
        case .leftShoulder: self = .l
        case .rightShoulder: self = .r
        case .leftTrigger: self = .l2
        case .rightTrigger: self = .r2
        case .leftStickPress: self = .l3
        case .rightStickPress: self = .r3
        case .select: self = .select
        case .start: self = .start
        case .dpadUp: self = .up
        case .dpadDown: self = .down
        case .dpadLeft: self = .left
        case .dpadRight: self = .right
        case .leftStickUp: self = .leftStickUp
        case .leftStickDown: self = .leftStickDown
        case .leftStickLeft: self = .leftStickLeft
        case .leftStickRight: self = .leftStickRight
        case .rightStickUp: self = .rightStickUp
        case .rightStickDown: self = .rightStickDown
        case .rightStickLeft: self = .rightStickLeft
        case .rightStickRight: self = .rightStickRight
        }
    }
}

/// How one libretro core reads the RetroPad for one console. Plain data
/// about the core, whichever frontend runs it.
struct LibretroPadMap: Sendable {
    /// A core option the layout depends on.
    struct Option: Sendable {
        let key: String
        let value: String
        /// What the core uses when the user never set it.
        let defaultValue: String
        /// Needed only by this player, by these controllers, or while this
        /// input has a button; nil for always.
        var player: Int?
        var controllerKeys: Set<String>?
        var input: String?
    }

    /// A multitap is the libretro device of the port it is in, by console
    /// controller, or a matter of core options. The cores number the pads
    /// on it on from the port's.
    struct Multitap: Sendable {
        var port = 1
        var devices: [String: Int] = [:]
        var options: [Option] = []
    }

    /// The RetroPad control that works each `ConsoleInput`.
    let targets: [String: RetroPad]
    /// libretro device per console controller, where the core needs more
    /// than "a gamepad".
    var devices: [String: Int] = [:]
    var options: [Option] = []
    /// How to plug in what a third player needs; nil where the core sees to
    /// it or cannot.
    var multitap: Multitap?
    /// Controllers two players share one of the console's ports for: the
    /// odd player's port takes both.
    var portSharingKeys: Set<String> = []
    /// Whether the core follows the mouse where a controller turns.
    var readsMouse = false

    /// The options for a launch; a multitap's replace a pad's.
    func options(with multitap: Multitap?) -> [Option] {
        guard let multitap else { return options }
        let replaced = Set(multitap.options.map(\.key))
        return options.filter { !replaced.contains($0.key) } + multitap.options
    }

    /// The libretro device for a player's port; nil where the core or the
    /// user decides.
    func device(for player: PlayerPad, among players: [PlayerPad]) -> Int? {
        if portSharingKeys.contains(player.controllerKey), player.player.isMultiple(of: 2) {
            let partner = players.first { $0.player == player.player - 1 }
            // Theirs is the port with both; one's own stays as it is.
            if partner == nil || partner?.controllerKey == player.controllerKey { return nil }
        }
        return devices[player.controllerKey]
    }
}

/// What OmniEmu knows about a libretro core's controls. Read from each
/// core's source; a core that is not listed keeps the user's settings.
struct LibretroCorePads: Sendable {
    /// "nestopia" for nestopia_libretro.dylib.
    let fileName: String
    /// The name the core reports, which RetroArch names its folders after.
    let libraryName: String
    let consoles: [String: LibretroPadMap]

    private init(_ fileName: String, _ libraryName: String, _ consoles: [String: LibretroPadMap]) {
        self.fileName = fileName
        self.libraryName = libraryName
        self.consoles = consoles
    }

    static func core(atPath path: String) -> LibretroCorePads? {
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        guard name.hasSuffix(suffix) else { return nil }
        return all.first { $0.fileName == name.dropLast(suffix.count) }
    }

    private static let suffix = "_libretro"

    // MARK: - Controls shared by cores

    private typealias Targets = [String: RetroPad]

    private static let dpad: Targets = [
        "dpad_up": .up, "dpad_down": .down, "dpad_left": .left, "dpad_right": .right,
    ]
    /// Joysticks without steps in between are d-pads to a core.
    private static let digitalStick: Targets = [
        "stick.up": .up, "stick.down": .down, "stick.left": .left, "stick.right": .right,
    ]
    private static let analogStick: Targets = [
        "stick.up": .leftStickUp, "stick.down": .leftStickDown,
        "stick.left": .leftStickLeft, "stick.right": .leftStickRight,
    ]

    private static func map(_ parts: Targets...) -> LibretroPadMap {
        LibretroPadMap(targets: parts.reduce(into: [:]) { $0.merge($1) { _, new in new } })
    }

    // MARK: - Nintendo

    private static let nes = map(dpad, ["button_a": .a, "button_b": .b, "button_select": .select, "button_start": .start])
    private static let gameBoy = nes
    private static let gameBoyAdvance = map(gameBoy.targets, ["shoulder_left": .l, "shoulder_right": .r])
    private static let snes = map(gameBoyAdvance.targets, ["button_x": .x, "button_y": .y])

    /// The right stick moves the stylus, which melonDS DS puts down with R2.
    private static let nintendoDS = map(snes.targets, [
        "stylus.up": .rightStickUp, "stylus.down": .rightStickDown, "stylus.left": .rightStickLeft, "stylus.right": .rightStickRight,
        "stylus.press": .r2, "microphone": .l3,
    ])

    /// Super Nintendo games look for it in the second port.
    private static let snesWithMultitap: LibretroPadMap = {
        var map = snes
        map.multitap = .init(port: 2, devices: ["snes": 0x101])
        return map
    }()

    private static func nes(swapOption key: String) -> LibretroPadMap {
        var map = nes
        map.options = [.init(key: key, value: "disabled", defaultValue: "disabled")]
        return map
    }

    /// The C buttons are the right stick in both of the cores' layouts;
    /// the others below are those of the standard one.
    private static func n64(alternateLayoutOption key: String, off: String) -> LibretroPadMap {
        var map = Self.map(dpad, analogStick, [
            "button_a": .b, "button_b": .y, "button_z": .l2, "button_start": .start,
            "shoulder_left": .l, "shoulder_right": .r,
            "button_c_up": .rightStickUp, "button_c_down": .rightStickDown,
            "button_c_left": .rightStickLeft, "button_c_right": .rightStickRight,
        ])
        map.options = [.init(key: key, value: off, defaultValue: off)]
        return map
    }

    // MARK: - Sega

    private static let masterSystem = map(dpad, ["button_1": .b, "button_2": .a])
    private static let gameGear = map(masterSystem.targets, ["button_start": .start])
    private static let genesis = map(dpad, [
        "button_a": .y, "button_b": .b, "button_c": .a, "button_x": .l, "button_y": .x, "button_z": .r,
        "button_mode": .select, "button_start": .start,
    ])

    /// ares and Genesis Plus GX plug in what the libretro device says. A bare
    /// gamepad lets them choose.
    private static let genesisByDevice: [String: LibretroPadMap] = {
        var genesis = Self.genesis
        let threeButtons = 0x101, sixButtons = 0x201
        genesis.devices = [
            "genesis": threeButtons, ConsoleControllerCatalog.sixButtonGenesisKey: sixButtons, "segacd": sixButtons,
        ]
        // The same pads on a Team Player.
        genesis.multitap = .init(devices: [
            "genesis": 0x601, ConsoleControllerCatalog.sixButtonGenesisKey: 0x701, "segacd": 0x701,
        ])
        return ["genesis": genesis, "segacd": genesis]
    }()
    private static let genesisPlusGX = genesisByDevice.merging(["sms": masterSystem, "gamegear": gameGear]) { map, _ in map }

    /// PicoDrive ignores the device and goes by its options.
    private static let picoDrive: [String: LibretroPadMap] = {
        var genesis = Self.genesis
        genesis.options = (1...2).flatMap { (player: Int) in
            [
                LibretroPadMap.Option(
                    key: "picodrive_input\(player)", value: "3 button pad", defaultValue: "3 button pad",
                    player: player, controllerKeys: ["genesis"]
                ),
                LibretroPadMap.Option(
                    key: "picodrive_input\(player)", value: "6 button pad", defaultValue: "3 button pad",
                    player: player, controllerKeys: [ConsoleControllerCatalog.sixButtonGenesisKey, "segacd"]
                ),
            ]
        }
        genesis.multitap = .init(options: [
            .init(key: "picodrive_input1", value: "team player", defaultValue: "3 button pad"),
        ])
        return ["genesis": genesis, "segacd": genesis, "sms": masterSystem, "gamegear": gameGear]
    }()

    /// BlastEm picks three or six buttons per game by itself.
    private static let blastEm = map(dpad, [
        "button_a": .b, "button_b": .a, "button_c": .r, "button_x": .y, "button_y": .x, "button_z": .l,
        "button_mode": .select, "button_start": .start,
    ])

    private static let saturn = map(dpad, [
        "button_a": .b, "button_b": .a, "button_c": .r, "button_x": .y, "button_y": .x, "button_z": .l,
        "shoulder_left": .l2, "shoulder_right": .r2, "button_start": .start,
    ])

    private static let beetleSaturn: LibretroPadMap = {
        var map = saturn
        map.multitap = .init(options: [
            .init(key: "beetle_saturn_multitap_port1", value: "enabled", defaultValue: "disabled"),
        ])
        return map
    }()

    // MARK: - NEC

    /// The TurboPad's turbo switches: cores call them hotkeys and ignore
    /// them unless an option says otherwise.
    private static func pcEngine(
        turboI: RetroPad = .x, turboII: RetroPad = .y, option key: String, on: String, off: String
    ) -> [String: LibretroPadMap] {
        let turbos: Targets = ["button_turbo_i": turboI, "button_turbo_ii": turboII]
        var map = Self.map(dpad, turbos, ["button_i": .a, "button_ii": .b, "button_select": .select, "button_run": .start])
        map.options = turbos.keys.sorted().map { .init(key: key, value: on, defaultValue: off, input: $0) }
        return ["pce": map, "pcenginecd": map]
    }

    // MARK: - Atari

    /// A core without a device number for a controller plugs in what its
    /// list of games says. "Stick" below is the RetroPad's left one, which
    /// turns a paddle by its speed.
    private static let turningPaddle: Targets = ["paddle.left": .leftStickLeft, "paddle.right": .leftStickRight]

    /// Port 1 takes a pair of paddles, read from pads 1 and 2, and port 2
    /// another pair, from pads 2 and 3 (libretro.cxx, update_input).
    private static let stella: LibretroPadMap = {
        var map = Self.map(digitalStick, turningPaddle, [
            "driving.left": .leftStickLeft, "driving.right": .leftStickRight, "button_fire": .b, "button_paddle": .b,
        ])
        map.devices = [ConsoleControllerCatalog.atariPaddleKey: 0x501, ConsoleControllerCatalog.atariDrivingKey: 0x601]
        map.portSharingKeys = [ConsoleControllerCatalog.atariPaddleKey]
        map.readsMouse = true
        return map
    }()

    /// Offers no choice: its other device is for adapters with two real
    /// paddles on one pad. The driving controller is the d-pad to it
    /// (Driving.cxx), and paddles have a button of their own.
    private static let stella2014 = map(digitalStick, turningPaddle, [
        "driving.left": .left, "driving.right": .right, "button_fire": .b, "button_paddle": .y,
    ])

    /// ProSystem's button 1 is the left one (Riot.c).
    private static let atari7800 = map(digitalStick, ["button_left": .b, "button_right": .a])

    /// Both sides' buttons are wired together, as on the real controller.
    /// The core's "Fire 1" is the trigger line, the lower pair.
    private static let atari5200: LibretroPadMap = {
        var map = Self.map(analogStick, [
            "button_fire_lower_left": .a, "button_fire_lower_right": .a,
            "button_fire_upper_left": .b, "button_fire_upper_right": .b,
            "button_start": .start, "button_pause": .select,
            "button_0": .r, "button_1": .r2, "button_2": .rightStickUp, "button_3": .l2, "button_4": .rightStickLeft,
            "button_5": .r3, "button_6": .rightStickRight, "button_7": .l3, "button_8": .rightStickDown,
            "button_9": .l, "button_star": .y, "button_hash": .x,
        ])
        // The keypad on the pad instead of a keyboard on the screen.
        map.devices = ["a5200": 0x101]
        return map
    }()

    private static let lynx = map(dpad, [
        "button_a": .a, "button_b": .b, "button_option1": .l, "button_option2": .r, "button_pause": .start,
    ])

    // MARK: - SNK

    private static let neoGeoPocket = map(digitalStick, ["button_a": .b, "button_b": .a, "button_option": .start])

    // MARK: - Cores

    static let all: [LibretroCorePads] = [
        .init("nestopia", "Nestopia", ["nes": nes(swapOption: "nestopia_button_shift")]),
        .init("mesen", "Mesen", ["nes": nes(swapOption: "mesen_shift_buttons_clockwise")]),
        .init("fceumm", "FCEUmm", ["nes": nes]),
        .init("quicknes", "QuickNES", ["nes": nes]),

        .init("ares", "ares", ["snes": snesWithMultitap].merging(genesisByDevice) { map, _ in map }),
        .init("snes9x", "Snes9x", ["snes": snesWithMultitap]),
        .init("snes9x2010", "Snes9x 2010", ["snes": snes]),
        .init("snes9x2005", "Snes9x 2005", ["snes": snes]),
        .init("snes9x2005_plus", "Snes9x 2005 Plus", ["snes": snes]),
        .init("bsnes", "bsnes", ["snes": snesWithMultitap]),
        .init("mednafen_supafaust", "Beetle Supafaust", ["snes": snes]),

        .init("mupen64plus_next", "Mupen64Plus-Next", [
            "n64": n64(alternateLayoutOption: "mupen64plus-alt-map", off: "False"),
        ]),
        .init("parallel_n64", "ParaLLEl N64", [
            "n64": n64(alternateLayoutOption: "parallel-n64-alt-map", off: "disabled"),
        ]),

        .init("gambatte", "Gambatte", ["gb": gameBoy, "gbc": gameBoy]),
        .init("sameboy", "SameBoy", ["gb": gameBoy, "gbc": gameBoy]),
        .init("gearboy", "Gearboy", ["gb": gameBoy, "gbc": gameBoy]),
        .init("tgbdual", "TGB Dual", ["gb": gameBoy, "gbc": gameBoy]),
        .init("mgba", "mGBA", ["gb": gameBoy, "gbc": gameBoy, "gba": gameBoyAdvance]),
        .init("vbam", "VBA-M", ["gb": gameBoy, "gbc": gameBoy, "gba": gameBoyAdvance]),
        .init("vba_next", "VBA Next", ["gba": gameBoyAdvance]),
        .init("gpsp", "gpSP", ["gba": gameBoyAdvance]),
        .init("mednafen_gba", "Beetle GBA", ["gba": gameBoyAdvance]),
        .init("melondsds", "melonDS DS", ["nds": nintendoDS]),

        .init("genesis_plus_gx", "Genesis Plus GX", genesisPlusGX),
        .init("picodrive", "PicoDrive", picoDrive),
        .init("blastem", "BlastEm", ["genesis": blastEm]),
        .init("gearsystem", "Gearsystem", ["sms": masterSystem, "gamegear": gameGear]),
        .init("mednafen_saturn", "Beetle Saturn", ["saturn": beetleSaturn]),
        .init("kronos", "Kronos", ["saturn": saturn]),
        .init("yabause", "Yabause", ["saturn": saturn]),
        // C and Z are the other way round here.
        .init("yabasanshiro", "YabaSanshiro", ["saturn": map(saturn.targets, ["button_c": .l, "button_z": .r])]),

        .init("mednafen_pce", "Beetle PCE", pcEngine(option: "pce_Turbo_Toggling", on: "toggle", off: "disabled")),
        .init("mednafen_pce_fast", "Beetle PCE Fast", pcEngine(
            option: "pce_fast_turbo_toggling", on: "enabled", off: "disabled"
        )),
        .init("mednafen_supergrafx", "Beetle SuperGrafx", pcEngine(
            option: "sgx_turbo_toggle", on: "switch", off: "disabled"
        )),
        .init("geargrafx", "Geargrafx", pcEngine(
            turboI: .r2, turboII: .l2, option: "geargrafx_turbo_toggle_hotkey", on: "Enabled", off: "Disabled"
        )),

        .init("stella", "Stella", ["a2600": stella]),
        .init("stella2014", "Stella 2014", ["a2600": stella2014]),
        .init("a5200", "a5200", ["a5200": atari5200]),
        .init("prosystem", "ProSystem", ["a7800": atari7800]),
        .init("handy", "Handy", ["lynx": lynx]),
        // By what the core reads (libretro.cpp, lynx/susie.h); the names it
        // shows have both pairs the other way round.
        .init("mednafen_lynx", "Beetle Lynx", ["lynx": map(lynx.targets, ["button_option1": .r, "button_option2": .l])]),
        .init("mednafen_ngp", "Beetle NeoPop", ["ngp": neoGeoPocket, "ngpc": neoGeoPocket]),
        .init("race", "RACE", ["ngp": neoGeoPocket, "ngpc": neoGeoPocket]),
    ]
}
