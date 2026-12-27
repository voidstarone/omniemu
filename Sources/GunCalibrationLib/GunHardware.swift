import Foundation
import GunIdentity

/// Light gun hardware models Mamer can identify by USB product id. The
/// classification derives from one descriptor table (`descriptors`), built
/// on the `GunIdentity` module's product ids, so the input pipeline, the
/// device scanner and the Preferences Controllers tab never disagree
/// about which gun a device is.
public enum GunModel: String, Equatable, Sendable {
    /// Older "3A-3H Retro Shooter" guns: composite absolute mouse +
    /// keyboard + silent joystick. UNREACHABLE today: no product id is
    /// known for this hardware, so the descriptor table has no entry for
    /// it, `retroShooterPIDs` is empty and `classify` never returns it
    /// (0x5750/0x5751, once attributed to it, are Reapers). The case
    /// stays because the Controllers tab still switches over it; give it
    /// a descriptor if a distinct product id is ever identified.
    case retroShooter
    /// Retro Shooter RS3 Reaper (VID 0x0483; PIDs 0x5750/0x5751 on the
    /// cabinet's guns, 0x5740/0x5741 in the manual):
    /// composite absolute mouse + keyboard + joystick; only mouse +
    /// keyboard stream by default, the joystick collection activates
    /// through the gun's own mode switch.
    case rs3Reaper
    /// MamerGunHID virtual absolute mouse (PIDs 0x6001/0x6002), one per
    /// gun slot; this is the device MAME registers as a lightgun in
    /// virtual-HID mode.
    case virtualGunMouse
    /// MamerGunHID virtual joystick (PIDs 0x6011/0x6012) published next
    /// to each virtual mouse; carries the gun's buttons for games that
    /// read joysticks.
    case virtualGunStick
    /// Any other device; shown in listings but carries no profile.
    case unknown

    /// Every device Mamer identifies, one row each. `classify`, the PID
    /// sets, `virtualSlot`, `virtualGunStickPID` and `productPlayer` all
    /// derive from this table: supporting a new product id means adding a
    /// row (and, for a new kind of gun, a case with its `displayName`).
    ///
    /// Product ids come from `GunIdentity`: the RS3 Reaper rows are
    /// `PhysicalGunIdentity.rs3ReaperProductIDs` (verified cabinet PIDs
    /// plus the manual's numbering), the virtual rows one mouse and one
    /// stick per `VirtualGunIdentity.slots`. The virtual pad (Xbox 360
    /// identity) is deliberately absent: it has never been classified.
    public static let descriptors: [GunDescriptor] = {
        let reapers = PhysicalGunIdentity.rs3ReaperProductIDs.sorted().map { productID in
            GunDescriptor(
                vendorID: PhysicalGunIdentity.vendorID,
                productID: Int32(productID),
                model: .rs3Reaper,
                player: PhysicalGunIdentity.reaperPlayer(forProductID: productID),
                isVirtual: false
            )
        }
        let virtuals = VirtualGunIdentity.slots.flatMap { slot -> [GunDescriptor] in
            let devices: [(model: GunModel, productID: Int?)] = [
                (.virtualGunMouse, VirtualGunIdentity.mouseProductID(slot: slot)),
                (.virtualGunStick, VirtualGunIdentity.stickProductID(slot: slot)),
            ]
            return devices.compactMap { device in
                device.productID.map { productID in
                    GunDescriptor(
                        vendorID: VirtualGunIdentity.vendorID,
                        productID: Int32(productID),
                        model: device.model,
                        player: slot,
                        isVirtual: true
                    )
                }
            }
        }
        return reapers + virtuals
    }()

    /// The table keyed by product id. Product ids are unique across rows
    /// (a duplicate is a programming error and traps at first use).
    private static let descriptorsByPID: [Int32: GunDescriptor] = Dictionary(
        uniqueKeysWithValues: descriptors.map { ($0.productID, $0) }
    )

    private static func productIDs(of model: GunModel) -> Set<Int32> {
        Set(descriptors.filter { $0.model == model }.map(\.productID))
    }

    /// Product ids of the older "3A-3H" hardware: EMPTY, because no
    /// distinct product id is known for it (see `retroShooter`). Verified
    /// 2026-11-25: the guns on the cabinet enumerate as 0x5750/0x5751 and
    /// send the RS3 Reaper key layout, so those PIDs belong to the Reaper
    /// set below.
    public static let retroShooterPIDs: Set<Int32> = productIDs(of: .retroShooter)
    /// RS3 Reaper PIDs: 0x5740/0x5741 from the manual, plus the cabinet's
    /// guns (0x5750/0x5751), which behave as Reapers (Reaper 2P key set
    /// verified with the gun-buttons probe).
    public static let rs3ReaperPIDs: Set<Int32> = productIDs(of: .rs3Reaper)
    public static let virtualGunMousePIDs: Set<Int32> = productIDs(of: .virtualGunMouse)
    public static let virtualGunStickPIDs: Set<Int32> = productIDs(of: .virtualGunStick)
    /// Every virtual mouse and stick the MamerGunHID dext publishes.
    public static let virtualPIDs: Set<Int32> = virtualGunMousePIDs.union(virtualGunStickPIDs)

    /// Physical guns Mamer treats as claimed (and hidden from the system
    /// event stream) by the MamerGunHID system extension in virtual-HID
    /// mode. Wider than what the dext really matches: see the open
    /// question on `PhysicalGunIdentity.rs3ReaperProductIDs`.
    public static let seizedPIDs: Set<Int32> = retroShooterPIDs.union(rs3ReaperPIDs)

    /// Model of a product id; `.unknown` when no descriptor names it. The
    /// vendor id is not consulted (callers pre-filter by vendor).
    public static func classify(pid: Int32) -> GunModel {
        descriptorsByPID[pid]?.model ?? .unknown
    }

    public var displayName: String {
        switch self {
        case .retroShooter: return "Retro Shooter"
        case .rs3Reaper: return "RS3 Reaper"
        case .virtualGunMouse: return "Mamer virtual gun mouse"
        case .virtualGunStick: return "Mamer virtual gun stick"
        case .unknown: return "Unknown device"
        }
    }

    /// Physical light guns, as opposed to the virtual devices the dext
    /// publishes in their place. Stated per case rather than derived from
    /// the table so `.retroShooter`, which has no descriptor, still
    /// counts as a physical gun.
    public var isPhysicalGun: Bool {
        self == .retroShooter || self == .rs3Reaper
    }

    /// Gun slot (1 or 2) for MamerGunHID virtual devices, keyed by PID;
    /// nil for physical devices. Slot assignment is deterministic by PID,
    /// so it survives replugs.
    public static func virtualSlot(pid: Int32) -> Int? {
        guard let descriptor = descriptorsByPID[pid], descriptor.isVirtual else { return nil }
        return descriptor.player
    }

    /// Product id of a gun slot's virtual joystick (slot 1 = 0x6011,
    /// slot 2 = 0x6012); nil for a slot the dext does not publish. The
    /// inverse of `virtualSlot(pid:)`: both read the same table rows.
    public static func virtualGunStickPID(slot: Int) -> Int32? {
        descriptors.first { $0.model == .virtualGunStick && $0.player == slot }?.productID
    }

    /// Player number the product identity implies: the "1" guns (0x5750,
    /// manual's 0x5740) are player 1, the "2" guns (0x5751, 0x5741) are
    /// player 2, and the virtual devices carry their slot. The dext fixes
    /// slots by this same product rule, so serial/recoil port assignment
    /// must agree with it: the gun's DIP switch selects the keyboard key
    /// set, it does NOT move the slot.
    public static func productPlayer(pid: Int32) -> Int? {
        descriptorsByPID[pid]?.player
    }
}

/// One row of `GunModel.descriptors`: a USB identity and what Mamer knows
/// about the device behind it.
public struct GunDescriptor: Equatable, Sendable {
    public let vendorID: Int
    public let productID: Int32
    public let model: GunModel
    /// Player number the identity implies: the gun's player for physical
    /// guns, the gun slot for virtual devices.
    public let player: Int?
    /// True for the devices the MamerGunHID dext publishes.
    public let isVirtual: Bool

    public init(vendorID: Int, productID: Int32, model: GunModel, player: Int?, isVirtual: Bool) {
        self.vendorID = vendorID
        self.productID = productID
        self.model = model
        self.player = player
        self.isVirtual = isVirtual
    }
}

/// One physical control on a light gun, with its default computer-mode
/// input and the MAME ports it most commonly drives. The profile data
/// comes from the Retro Shooter user manual (computer-mode button
/// instructions); MAME port suggestions are conventions, not bindings —
/// the ctrlr file still owns the real mapping.
public struct GunControl: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case trigger
        case button
        case dpad
        case stick
        case dipSwitch
        case slide
        case led
    }

    public let id: String
    public let name: String
    public let kind: Kind
    /// Default computer-mode inputs, e.g. "Mouse left button",
    /// "Keyboard 1 (hold 4 s = Esc)".
    public let defaultInputs: [String]
    /// Suggested MAME ports the control usually drives, e.g. P1_BUTTON1.
    /// Empty when the control has no direct port (LEDs, DIP switch).
    public let mamePorts: [String]
    /// One-sentence explanation shown under the control.
    public let note: String?

    public init(id: String, name: String, kind: Kind, defaultInputs: [String], mamePorts: [String], note: String?) {
        self.id = id
        self.name = name
        self.kind = kind
        self.defaultInputs = defaultInputs
        self.mamePorts = mamePorts
        self.note = note
    }
}

/// Keyboard keys one RS3 Reaper sends in computer mode. The gun's SW1
/// DIP switch picks its player number, and the player number selects the
/// key set: the 1P gun types one layout, the 2P gun another, so the keys
/// a gun sends identify its switch position.
public struct ReaperKeyMap: Equatable, Sendable {
    /// D-pad (rear grip, thumb): four directions plus center press.
    public let dpad: DirectionKeys
    /// Second stick (front grip): four directions plus center press.
    public let stick: DirectionKeys
    /// Reload/start button: sends this key, Esc when held 4 seconds.
    public let reloadKey: String
    /// Second side button: sends this key, Esc when held 4 seconds.
    public let auxHoldKey: String
    /// Third auxiliary key (no hold behavior in the manual).
    public let auxKey: String

    public struct DirectionKeys: Equatable, Sendable {
        public let up: String
        public let down: String
        public let left: String
        public let right: String
        public let press: String

        public init(up: String, down: String, left: String, right: String, press: String) {
            self.up = up
            self.down = down
            self.left = left
            self.right = right
            self.press = press
        }
    }

    /// Computer-mode layout for the gun whose DIP switch reads 1P
    /// (Retro Shooter manual §3.4.3, left diagram).
    public static let player1 = ReaperKeyMap(
        dpad: DirectionKeys(up: "T", down: "Y", left: "←", right: "→", press: "Q"),
        stick: DirectionKeys(up: "R", down: "F", left: "D", right: "G", press: "T"),
        reloadKey: "1",
        auxHoldKey: "6",
        auxKey: "3"
    )

    /// Computer-mode layout for the gun whose DIP switch reads 2P
    /// (Retro Shooter manual §3.4.3, right diagram). Verified with the
    /// gun-buttons probe 2026-11-25: d-pad U/V/W/X, reload key 2, and
    /// the aux/hold button sends key 6 — the manual's key 8 was wrong.
    public static let player2 = ReaperKeyMap(
        dpad: DirectionKeys(up: "U", down: "V", left: "W", right: "X", press: "S"),
        stick: DirectionKeys(up: "I", down: "K", left: "J", right: "L", press: "Y"),
        reloadKey: "2",
        auxHoldKey: "6",
        auxKey: "4"
    )

    /// The map for a player number (1 or 2); nil for any other value.
    public static func map(forPlayer player: Int) -> ReaperKeyMap? {
        switch player {
        case 1: return .player1
        case 2: return .player2
        default: return nil
        }
    }

    /// Every key the gun emits, for player-switch classification: a key
    /// from one set identifies the gun as that player. Arrow keys are
    /// normalized to usage names so classification can compare usages.
    public var allKeys: Set<String> {
        func directions(_ keys: DirectionKeys) -> [String] {
            [keys.up, keys.down, keys.left, keys.right, keys.press]
                .map { key in
                    key == "←" ? "KEYCODE_LEFT" : key == "→" ? "KEYCODE_RIGHT" : key
                }
        }
        return Set([reloadKey, auxHoldKey, auxKey]
            + directions(dpad)
            + directions(stick))
    }

    /// Keys unique to this player's key set. The manual's two layouts are
    /// NOT fully disjoint — the 1P d-pad down and the 2P stick press both
    /// type "Y" — so a classifier must only trust keys that belong to
    /// exactly one player.
    public var distinctiveKeys: Set<String> {
        allKeys.subtracting(Self.sharedKeys)
    }

    /// Keys both player layouts emit; these carry no player information.
    public static let sharedKeys: Set<String> = {
        player1.allKeys.intersection(player2.allKeys)
    }()

    /// Whether the distinctive key sets share no key, so classification
    /// by elimination stays unambiguous (the full sets may still overlap
    /// on shared keys).
    public static var distinctiveSetsAreDisjoint: Bool {
        player1.distinctiveKeys.isDisjoint(with: player2.distinctiveKeys)
    }

    /// HID keyboard usage to the key string the gun layouts use: letters
    /// uppercased, digits as-is, arrows normalized to KEYCODE_LEFT /
    /// KEYCODE_RIGHT like `allKeys`. Returns nil for usages no layout
    /// emits.
    public static func keyName(forUsage usage: UInt32) -> String? {
        if usage >= 0x04 && usage <= 0x1D {
            return String(UnicodeScalar(UInt8(usage - 0x04 + 0x41)))
        }
        switch usage {
        case 0x1E...0x27:
            return usage == 0x27 ? "0" : String(usage - 0x1D)
        case 0x4F: return "KEYCODE_RIGHT"
        case 0x50: return "KEYCODE_LEFT"
        case 0x51: return "KEYCODE_DOWN"
        case 0x52: return "KEYCODE_UP"
        default: return nil
        }
    }

    /// Player (1 or 2) whose distinctive key set contains this keyboard
    /// usage; nil for shared keys (Y, 6) or usages no layout emits.
    /// Both players now have distinctive keys, so classification is a
    /// direct set test instead of the old elimination rule (which only
    /// worked for the 3A-3H guns where P2 sent arrows).
    public static func player(forUsage usage: UInt32) -> Int? {
        guard let key = keyName(forUsage: usage) else { return nil }
        if player1.distinctiveKeys.contains(key) { return 1 }
        if player2.distinctiveKeys.contains(key) { return 2 }
        return nil
    }
}

/// Static hardware facts for the RS3 Reaper, used by the Preferences
/// Controllers tab to identify the gun and draw its control layout.
/// Data from the Retro Shooter 2025 user manual (§1, §3.4.3, §5.3).
public enum RS3ReaperProfile {
    public static let vendorID = PhysicalGunIdentity.vendorID
    public static let productIDs: Set<Int32> = GunModel.rs3ReaperPIDs

    /// USB interfaces the gun exposes; only mouse + keyboard stream by
    /// default (manual §5.3.5).
    public static let interfaces: [String] = ["Mouse", "Keyboard", "Joystick"]

    /// Controls in display order (the Controllers tab lists them top to
    /// bottom in this order).
    public static let controls: [GunControl] = [
        GunControl(
            id: "slide",
            name: "Motorized slide",
            kind: .slide,
            defaultInputs: ["Serial commands Z0–Z6 (recoil/reload)"],
            mamePorts: [],
            note: "The barrel slide is driven by recoil output, not by MAME input."
        ),
        GunControl(
            id: "dpad",
            name: "D-pad (rear grip)",
            kind: .dpad,
            defaultInputs: ["1P gun: T / Y / ← / →, press Q", "2P gun: U / V / W / X, press S"],
            mamePorts: ["P1_JOYSTICK_UP…", "P2_JOYSTICK_UP…"],
            note: "Eight-way switch typing keyboard keys in mouse + keyboard mode."
        ),
        GunControl(
            id: "trigger",
            name: "Trigger",
            kind: .trigger,
            defaultInputs: ["Mouse left button"],
            mamePorts: ["P1_BUTTON1", "P2_BUTTON1"],
            note: "The aim X/Y come from the same mouse device's absolute axes."
        ),
        GunControl(
            id: "sideButton",
            name: "Side button (mouse right)",
            kind: .button,
            defaultInputs: ["Mouse right button (Button 2)"],
            mamePorts: ["P1_BUTTON2", "P2_BUTTON2"],
            note: "Free for a secondary action (bomb, cover, reload). A foot pedal plugged into the gun shares this same button signal — untangling them is still open work."
        ),
        GunControl(
            id: "reloadButton",
            name: "Small handle button (front barrel)",
            kind: .button,
            defaultInputs: ["1P gun: key 1, 2P gun: key 2 (verified)", "Esc when held 4 s"],
            mamePorts: ["P1_START1", "P2_START1"],
            note: "Front barrel. Default MAME binding: START1 (arrives via the virtual stick's button 4). Hold 4 seconds acts as Esc to exit games. Verified with the gun-buttons probe: the 2P gun sends key 2. Can swap roles with the magazine button (manual §5.3.2)."
        ),
        GunControl(
            id: "auxHoldButton",
            name: "Aux/hold button (rear barrel)",
            kind: .button,
            defaultInputs: ["Key 6 on both player guns (verified 2P)", "Esc when held 4 s"],
            mamePorts: [],
            note: "The manual maps this to key 8 for the 2P gun, but the cabinet's gun sends key 6 — same as the 1P gun. Verified 2026-11-25."
        ),
        GunControl(
            id: "magazineButton",
            name: "Big magazine button",
            kind: .button,
            defaultInputs: ["Mouse middle button (Button 3, verified)"],
            mamePorts: [],
            note: "Bottom of the grip; doubles as mouse middle button. Hold while plugging in to swap reload roles (manual §5.3.2)."
        ),
        GunControl(
            id: "stick",
            name: "Stick (front grip)",
            kind: .stick,
            defaultInputs: ["1P gun: R / F / D / G, press T", "2P gun: I / K / J / L, press Y"],
            mamePorts: ["P1_JOYSTICK_UP…", "P2_JOYSTICK_UP…"],
            note: "In joystick mode this becomes real game-controller axes and buttons; in default mode it types keys."
        ),
        GunControl(
            id: "dipSwitch",
            name: "SW1 DIP switch",
            kind: .dipSwitch,
            defaultInputs: ["Player number 1P–4P + recoil mode"],
            mamePorts: [],
            note: "Set before connecting USB. The player position selects the keyboard key set the gun types."
        ),
        GunControl(
            id: "leds",
            name: "Ammo LEDs (5 per side)",
            kind: .led,
            defaultInputs: ["Serial commands Z1–Z5 set the lit count"],
            mamePorts: [],
            note: "Orange = bullets left, red = spent; driven by recoil output. Idle (no game): Mamer sends Z1/Z2 so the lit count shows the player number, and replays it on each trigger pull."
        ),
    ]

    /// Copy shown when the tab explains how the gun appears to MAME.
    public static let inputModeNote = """
    The Reaper enumerates as three USB devices — mouse, keyboard and
    joystick — but only mouse + keyboard stream by default; the joystick
    collection activates through the gun's own mode switch (hold the start
    button and push the stick right 3 s; LED3 yellow = joystick mode).
    MAME sees the gun as an absolute mouse plus a keyboard, so aim and
    trigger come from the mouse device and every other control arrives as
    a key.
    """

    /// Copy for the gamepad role: the same gun doubles as a game
    /// controller (NES-style pad) once joystick mode is on.
    public static let gamepadModeNote = """
    Gamepad role: in joystick mode the gun acts as a game controller, so
    it can play NES-style games as a pad (d-pad + buttons) instead of a
    gun. The mode is switched on the gun itself — hold the start button
    and push the stick right 3 s (LED3 yellow) — and is NOT remembered
    across power cycles, so it must be re-toggled each session. MAME sees
    the gamepad as a joystick device (JOYCODE_<n>); assign it through the
    gamepad row like any other pad. The exact button-to-A/B/Start/Select
    layout is not published in the manual — verify it with MAME's input
    test once the gun is connected. (Future work: the recoil service could
    send the serial ZJ/ZM commands to switch the mode automatically at
    game start — see RS3Command.)
    """
}
