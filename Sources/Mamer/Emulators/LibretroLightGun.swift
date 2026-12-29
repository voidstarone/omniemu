import Foundation

/// A console's light gun as its core knows it: what goes into which port,
/// and the core options that hide the crosshair, which real guns do not
/// need. Device ids come from each core's source.
struct LibretroLightGun: Equatable, Sendable {
    /// Which of a console's games a gun is for.
    enum Games: Equatable, Sendable {
        /// Every game no other gun is made for.
        case others
        /// The games whose titles hold one of `named` and none of `except`.
        case titled(_ named: [String], except: [String] = [])

        func isNamed(_ title: String) -> Bool {
            guard case let .titled(named, except) = self else { return false }
            func holds(_ name: String) -> Bool { title.localizedCaseInsensitiveContains(name) }
            return named.contains(where: holds) && !except.contains(where: holds)
        }
    }

    /// The same gun in `ConsoleGunCatalog`.
    let key: String
    /// The games it plays, by console.
    let games: [String: Games]
    /// Libretro device id by port. Ports count from 0.
    let devices: [Int: Int]
    let options: [String: String]
    /// The player's flag for guns it must treat specially (`GunKind`).
    var playerFlag: String?
    /// The player's names (`GunButtonLayout.Action`) for the gun's inputs,
    /// where they differ from the usual ones. What a core does with A and B
    /// comes from its source.
    var actions: [String: String] = [:]
    /// What single buttons do besides, where no input of the gun is it.
    var constantActions: [String: GunPadButton] = [:]

    /// The names inputs called alike have on every gun.
    private static let usualActions = [
        "trigger": "trigger", "offscreen": "offscreen", "button_start": "start",
        "dpad_up": "up", "dpad_down": "down", "dpad_left": "left", "dpad_right": "right",
    ]

    /// Konami's games take only its own Justifier.
    private static let konami = "lethal enforcers"

    private static let zapper = LibretroLightGun(
        key: ConsoleGunCatalog.zapperKey, games: ["nes": .others],
        devices: [1: 262],
        options: ["nestopia_show_crosshair": "disabled"],
        playerFlag: "--zapper"
    )
    private static let superScope = LibretroLightGun(
        key: ConsoleGunCatalog.superScopeKey, games: ["snes": .others],
        devices: [1: 260],
        options: ["snes9x_superscope_crosshair": "0"],
        actions: ["button_fire": "trigger", "button_cursor": "a", "switch_turbo": "b", "button_pause": "start"]
    )
    /// The second Justifier plugs into the first, which Snes9x calls port 2.
    private static let snesJustifiers = LibretroLightGun(
        key: ConsoleGunCatalog.snesJustifierKey, games: ["snes": .titled([konami])],
        devices: [1: 516, 2: 772],
        options: ["snes9x_justifier1_crosshair": "0", "snes9x_justifier2_crosshair": "0"]
    )
    private static let menacer = LibretroLightGun(
        key: ConsoleGunCatalog.menacerKey, games: ["genesis": .others, "segacd": .others],
        devices: [1: 516],
        options: [:],
        actions: ["button_a": "b", "button_b": "a", "button_c": "start"]
    )
    /// The Master System takes it in the first port; the pad moves over.
    private static let phaser = LibretroLightGun(
        key: ConsoleGunCatalog.phaserKey, games: ["sms": .others], devices: [0: 260], options: [:]
    )
    private static let genesisJustifiers = LibretroLightGun(
        key: ConsoleGunCatalog.genesisJustifierKey,
        games: ["genesis": .titled([konami]), "segacd": .titled([konami, "snatcher"])],
        devices: [1: 772], options: [:]
    )

    /// The core's guns see light only in what its software renderer draws.
    private static let playStationOptions = [
        "beetle_psx_hw_gun_cursor": "off",
        "beetle_psx_hw_renderer": "software",
    ]
    private static let gunCon = LibretroLightGun(
        key: ConsoleGunCatalog.gunConKey, games: ["psx": .others],
        devices: [0: 260, 1: 260],
        options: playStationOptions,
        actions: ["button_a": "a", "button_b": "b"]
    )
    private static let playStationJustifier = LibretroLightGun(
        key: ConsoleGunCatalog.playStationJustifierKey,
        // They do not know Namco's GunCon. The trilogy's sequel does.
        games: ["psx": .titled(
            [konami, "die hard trilogy", "area 51", "crypt killer", "horned owl"], except: ["die hard trilogy 2"]
        )],
        devices: [0: 516, 1: 516],
        options: playStationOptions,
        actions: ["button_back": "a"]
    )
    private static let stunner = LibretroLightGun(
        key: ConsoleGunCatalog.stunnerKey, games: ["saturn": .others],
        devices: [0: 516, 1: 516],
        options: ["beetle_saturn_virtuagun_crosshair": "Off", "beetle_saturn_virtuagun_input": "Lightgun"]
    )
    private static let dreamcastGun = LibretroLightGun(
        key: ConsoleGunCatalog.dreamcastKey, games: ["dreamcast": .others], devices: [0: 4, 1: 4], options: [:], actions: ["button_b": "a"]
    )

    /// The core plugs them into the USB ports, beside the pads.
    private static let gunCon2 = LibretroLightGun(
        key: ConsoleGunCatalog.gunCon2Key, games: ["ps2": .others],
        devices: [:],
        options: ["pcsx2_lightgun": "both", "pcsx2_lightgun_crosshair": "disabled"],
        playerFlag: "--guncon2",
        actions: ["button_a": "a", "button_b": "b", "button_c": "c", "button_select": "select"]
    )

    /// The angles go with `WiiRemotePointer.screenShare`: together they put
    /// the game's cursor where the gun aims, measured in Ghost Squad.
    private static let wiiRemote = LibretroLightGun(
        key: ConsoleGunCatalog.wiiRemoteKey, games: ["wii": .others],
        devices: [0: 1, 1: 1],
        options: [
            "dolphin_ir_mode": "2", "dolphin_ir_yaw": "100", "dolphin_ir_pitch": "100", "dolphin_ir_offset": "15",
        ],
        playerFlag: "--wii-remotes",
        actions: [
            "button_b": "trigger", "button_a": "a", "button_1": "b", "button_2": "c",
            "button_plus": "start", "button_minus": "select",
        ]
    )

    /// The stick must point exactly where the gun does.
    private static let move = LibretroLightGun(
        key: ConsoleGunCatalog.moveKey, games: ["ps3": .others],
        devices: [:],
        options: ["rpcs3_stick_anti_deadzone": "0", "rpcs3_stick_deadzone": "0"],
        playerFlag: "--moves",
        actions: [
            "button_move": "a", "button_cross": "b", "button_circle": "c", "button_select": "select",
            "button_square": "left", "button_triangle": "up",
        ]
    )

    /// MAME draws its own crosshairs, which the player blanks. The magazine
    /// button is the game's third button in MAME; on a gun it also reloads.
    private static let arcade = LibretroLightGun(
        key: ConsoleGunCatalog.arcadeKey, games: [MAMELauncher.arcadeConsoleKey: .others],
        devices: [:],
        options: ["mame_lightgun_mode": "lightgun"],
        actions: ["button_2": "a", "button_3": "b", "button_coin": "select"],
        constantActions: ["offscreen": .faceWest]
    )

    static let all = [
        zapper, superScope, snesJustifiers, menacer, phaser, genesisJustifiers, gunCon, playStationJustifier, gunCon2, stunner,
        dreamcastGun, wiiRemote, move, arcade,
    ]

    /// The gun `title` was made for; nil on consoles without one.
    static func gun(consoleKey: String, title: String) -> LibretroLightGun? {
        all.first { $0.games[consoleKey]?.isNamed(title) == true } ?? all.first { $0.games[consoleKey] == .others }
    }

    /// The player's flags for the gun itself; its ports and options join
    /// the console's in `portArguments`.
    var arguments: [String] {
        ["--guns"] + (playerFlag.map { [$0] } ?? [])
    }

    /// The player's flags for what the guns' buttons do.
    func buttonArguments(_ layouts: [Int: GunLayout]) -> [String] {
        let actions = Self.usualActions.merging(actions) { _, own in own }
        return layouts.sorted { $0.key < $1.key }.flatMap { slot, layout in
            layout.bindings.keys.sorted().flatMap { input -> [String] in
                guard let action = actions[input] else { return [] }
                let buttons = layout.buttons(for: input).map { String($0.rawButton) }.joined(separator: ",")
                return ["--gun-button", "\(slot):\(action)=\(buttons)"]
            } + constantActions.sorted { $0.key < $1.key }.flatMap {
                ["--gun-button", "\(slot):\($0.key)=\($0.value.rawButton)"]
            }
        }
    }

    static func portArguments(devices: [Int: Int], options: [String: String]) -> [String] {
        devices.sorted { $0.key < $1.key }.flatMap { ["--device", "\($0.key)=\($0.value)"] }
            + options.sorted { $0.key < $1.key }.flatMap { ["--option", "\($0.key)=\($0.value)"] }
    }
}
