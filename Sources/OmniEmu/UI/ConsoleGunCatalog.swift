import Foundation

/// A console's light gun as something the players' own guns stand in for.
struct ConsoleGun: Sendable {
    /// Saved in layouts: do not rename.
    let key: String
    /// `ConsoleCatalog.Console` keys of the consoles it plugs into.
    let consoleKeys: [String]
    let model: ControllerModelDescriptor
    /// What the players' guns do until the user changes it, by input id.
    let defaults: PadBindings
}

/// The light guns the emulators can play, as controllers. Adding a gun
/// means adding a row here, its model file, and its buttons' names to the
/// emulators that have it.
///
/// Every gun follows two rules: the front barrel is Start, and the magazine
/// button shoots off screen, which is how most games reload.
enum ConsoleGunCatalog {
    static let gunConKey = "psx-guncon"
    static let playStationJustifierKey = "psx-justifier"
    static let gunCon2Key = "ps2-guncon2"
    static let playStation2GunConKey = "ps2-guncon"
    static let moveKey = "ps3-move"
    static let arcadeKey = "arcade-gun"
    static let zapperKey = "nes-zapper"
    static let superScopeKey = "snes-superscope"
    static let snesJustifierKey = "snes-justifier"
    static let menacerKey = "genesis-menacer"
    static let genesisJustifierKey = "genesis-justifier"
    static let phaserKey = "sms-phaser"
    static let stunnerKey = "saturn-stunner"
    static let dreamcastKey = "dreamcast-gun"
    static let wiiRemoteKey = "wii-gun"

    static func gun(forKey key: String) -> ConsoleGun? {
        guns.first { $0.key == key }
    }

    /// Keys of the guns a console can be played with, the usual one first.
    static func keys(forConsoleKey key: String) -> [String] {
        guns.filter { $0.consoleKeys.contains(key) }.map(\.key)
    }

    private typealias Control = ControllerModelDescriptor.Control

    private static let rightSide = ControllerViewAngle(yaw: 180)
    private static let behind = ControllerViewAngle(yaw: -60, pitch: 15)
    private static let straightBehind = ControllerViewAngle(yaw: -85)
    private static let above = ControllerViewAngle(yaw: -15, pitch: 45)
    private static let inFront = ControllerViewAngle(yaw: 45, pitch: -30)
    private static let below = ControllerViewAngle(pitch: -60)

    private static func control(_ id: String, _ label: LocalizedStringResource, _ angle: ControllerViewAngle? = nil) -> Control {
        Control(id: id, label: label, nodeNames: [id], viewAngle: angle)
    }

    private static let trigger = control("trigger", "Trigger")

    /// Done by aiming beside the screen, so no part of the gun is it.
    private static func offscreen(shownAt node: String) -> Control {
        Control(id: "offscreen", label: "Off screen", nodeNames: [node], isMotion: true)
    }

    private static func dpad(_ angle: ControllerViewAngle?) -> [Control] {
        [
            control("dpad_up", "D-pad up", angle), control("dpad_down", "D-pad down", angle),
            control("dpad_left", "D-pad left", angle), control("dpad_right", "D-pad right", angle),
        ]
    }

    private static func gun(
        _ key: String, _ consoleKeys: [String], _ name: LocalizedStringResource, _ resource: String, _ controls: [Control],
        _ defaults: PadBindings = [:], aimedWith front: String? = "muzzle"
    ) -> ConsoleGun {
        let model = ControllerModelDescriptor(
            displayName: name, resourceName: resource, controls: controls + (front.map { [offscreen(shownAt: $0)] } ?? [])
        )
        let bindings = common.merging(defaults) { _, own in own }
        return ConsoleGun(
            key: key, consoleKeys: consoleKeys, model: model,
            defaults: model.controls.flatMap(\.inputs).reduce(into: [:]) { $0[$1.id] = bindings[$1.id] ?? [] }
        )
    }

    private static let common: PadBindings = [
        "trigger": [.south], "offscreen": [.west], "button_start": [.north],
        "dpad_up": [.dpadUp], "dpad_down": [.dpadDown], "dpad_left": [.dpadLeft], "dpad_right": [.dpadRight],
    ]

    static let guns: [ConsoleGun] = [
        gun(arcadeKey, ["arcade"], "Arcade Light Gun", "gun_arcade", [
            trigger, control("button_2", "Button 2"), control("button_3", "Button 3"),
            control("button_start", "Start"), control("button_coin", "Coin"),
        ], [
            "button_2": [.east], "button_3": [.west], "button_coin": [.select],
            // MAME has no button for shooting off screen.
        ], aimedWith: nil),
        // It has no Start: games start with its B button.
        gun(gunConKey, ["psx"], "Namco GunCon", "gun_guncon", [
            trigger, control("button_a", "A"), control("button_b", "B", rightSide),
        ], ["button_a": [.east], "button_b": [.north]]),
        gun(playStationJustifierKey, ["psx"], "Konami Justifier", "gun_justifier_psx", [
            trigger, control("button_start", "Start"), control("button_back", "Special", behind),
        ], ["button_back": [.east]]),
        // The pedal sends the side button's signal, and games take cover with B.
        gun(gunCon2Key, ["ps2"], "Namco GunCon 2", "gun_guncon2", [
            trigger, control("button_a", "A"), control("button_b", "B", rightSide), control("button_c", "C", below),
            control("button_start", "Start"), control("button_select", "Select"),
        ] + dpad(behind), [
            "button_a": [.select], "button_b": [.east], "button_c": [.leftShoulder], "button_select": [.start],
        ]),
        // The PlayStation's gun, which some games take instead.
        gun(playStation2GunConKey, ["ps2"], "Namco GunCon", "gun_guncon", [
            trigger, control("button_a", "A"), control("button_b", "B", rightSide),
        ], ["button_a": [.east], "button_b": [.north]]),
        gun(moveKey, ["ps3"], "PlayStation Move", "gun_psmove", [
            control("trigger", "T (trigger)", rightSide), control("button_move", "Move"),
            control("button_cross", "Cross"), control("button_circle", "Circle"),
            control("button_square", "Square"), control("button_triangle", "Triangle"),
            control("button_start", "Start", ControllerViewAngle(yaw: -90)),
            control("button_select", "Select", ControllerViewAngle(yaw: 90)),
        ], [
            // The d-pad, which a Move lacks, has the places of the four symbols.
            "button_move": [.east], "button_cross": [.select, .dpadDown], "button_circle": [.leftShoulder, .dpadRight],
            "button_square": [.dpadLeft], "button_triangle": [.dpadUp], "button_select": [.start],
        ], aimedWith: "sphere"),
        gun(zapperKey, ["nes"], "NES Zapper", "gun_zapper", [
            trigger,
            // The Zapper has a trigger only; the pad beside it starts games.
            Control(id: "button_start", label: "Start", nodeNames: ["body"], isMotion: true),
        ]),
        gun(superScopeKey, ["snes"], "Super Scope", "gun_superscope", [
            control("button_fire", "Fire", above), control("button_cursor", "Cursor", ControllerViewAngle(yaw: -58, pitch: 5)),
            control("button_pause", "Pause", above), control("switch_turbo", "Turbo", above),
        ], [
            "button_fire": [.south], "button_cursor": [.east], "button_pause": [.north], "switch_turbo": [.select],
        ]),
        gun(snesJustifierKey, ["snes"], "Konami Justifier", "gun_justifier", [trigger, control("button_start", "Start")]),
        gun(menacerKey, ["genesis", "segacd"], "Sega Menacer", "gun_menacer", [
            trigger, control("button_a", "A", inFront), control("button_b", "B", inFront), control("button_c", "C", inFront),
        ], ["button_a": [.select], "button_b": [.east], "button_c": [.north]]),
        gun(genesisJustifierKey, ["genesis", "segacd"], "Konami Justifier", "gun_justifier", [
            trigger, control("button_start", "Start"),
        ]),
        gun(phaserKey, ["sms"], "Light Phaser", "gun_lightphaser", [trigger]),
        gun(stunnerKey, ["saturn"], "Sega Stunner", "gun_stunner", [trigger, control("button_start", "Start")]),
        gun(dreamcastKey, ["dreamcast"], "Dreamcast Gun", "gun_dreamcast", [
            trigger, control("button_b", "B", straightBehind), control("button_start", "Start", straightBehind),
        ] + dpad(straightBehind), ["button_b": [.east]]),
        gun(wiiRemoteKey, ["wii"], "Wii Remote", "pad_wii_remote", [
            control("button_b", "B (trigger)", rightSide), control("button_a", "A"),
            control("button_plus", "+"), control("button_minus", "−"),
            control("button_1", "1"), control("button_2", "2"),
        ] + dpad(nil), [
            "button_b": [.south], "button_a": [.east], "button_plus": [.north], "button_minus": [.start],
            "button_1": [.select], "button_2": [.leftShoulder],
        ], aimedWith: "infrared_window"),
    ]
}
