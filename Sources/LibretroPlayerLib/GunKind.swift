/// Everything the player holds in one frame, as the core will read it.
public struct ControllerInput: Sendable {
    public var guns: [GunState]
    public var pads: [JoypadState]
    public var analogs: [AnalogState]

    public init(guns: [GunState], pads: [JoypadState], analogs: [AnalogState]) {
        self.guns = guns
        self.pads = pads
        self.analogs = analogs
    }

    mutating func padUpToGuns() {
        while pads.count < guns.count { pads.append(JoypadState()) }
    }
}

/// Makes the guns do what the console's own guns did.
public protocol GunAdapting: Sendable {
    /// Called once per frame, with a pad for the first player at least.
    mutating func adapt(_ input: inout ControllerInput)
}

/// A kind of gun some console had, picked with a flag of its own.
public struct GunKind: Equatable, Sendable {
    /// Nil for guns that need no special care.
    public let flag: String?
    /// The core asks where the guns point as it would ask a touch screen.
    let readsPointer: Bool
    public let makeAdapter: @Sendable () -> any GunAdapting

    init(flag: String?, readsPointer: Bool = false, makeAdapter: @escaping @Sendable () -> any GunAdapting) {
        self.flag = flag
        self.readsPointer = readsPointer
        self.makeAdapter = makeAdapter
    }

    public static func == (left: GunKind, right: GunKind) -> Bool { left.flag == right.flag }

    public static let plain = GunKind(flag: nil) { PlainGunAdapterImpl() }
    public static let zapper = GunKind(flag: "--zapper") { ZapperAdapterImpl() }
    public static let gunCon2 = GunKind(flag: "--guncon2") { GunCon2AdapterImpl() }
    public static let wiiRemote = GunKind(flag: "--wii-remotes", readsPointer: true) { WiiRemoteAdapterImpl() }
    public static let move = GunKind(flag: "--moves") { MoveAdapterImpl() }
    /// Those of arcade boards that do not go by the aim to tell a shot outside
    /// the picture, but have a switch for it.
    public static let screenSwitch = GunKind(flag: "--screen-switch") { ScreenSwitchAdapterImpl() }

    static let flagged = [zapper, gunCon2, wiiRemote, move, screenSwitch]
}

/// The guns' own d-pads play along with the first pad, as most consoles'
/// guns had none.
struct PlainGunAdapterImpl: GunAdapting {
    func adapt(_ input: inout ControllerInput) {
        input.pads[0] = input.guns.reduce(input.pads[0]) { $0.union($1.pad) }
    }
}

/// A Zapper has a trigger only, which closes for a moment; Start is the
/// pad's.
struct ZapperAdapterImpl: GunAdapting {
    private var triggers: [ZapperTrigger] = []

    mutating func adapt(_ input: inout ControllerInput) {
        PlainGunAdapterImpl().adapt(&input)
        if input.guns.contains(where: \.start) { input.pads[0][.start] = true }
        while triggers.count < input.guns.count { triggers.append(ZapperTrigger()) }
        for index in input.guns.indices {
            input.guns[index] = triggers[index].apply(to: input.guns[index])
        }
    }
}

/// The core takes the right stick's button of a gun's port for the
/// calibration shot.
struct GunCon2AdapterImpl: GunAdapting {
    private var triggers: [GunCon2Trigger] = []

    mutating func adapt(_ input: inout ControllerInput) {
        input.padUpToGuns()
        while triggers.count < input.guns.count { triggers.append(GunCon2Trigger(player: triggers.count)) }
        for index in input.guns.indices {
            input.guns[index].hasOffscreenButton = true
            if triggers[index].calibrates(&input.guns[index]) { input.pads[index][.r3] = true }
        }
    }
}

/// MAME has the switch as the gun's second button, which nobody would press
/// after shooting beside the screen. So a shot there presses it.
struct ScreenSwitchAdapterImpl: GunAdapting {
    func adapt(_ input: inout ControllerInput) {
        PlainGunAdapterImpl().adapt(&input)
        for index in input.guns.indices {
            let gun = input.guns[index]
            if gun.isOffscreen, gun.trigger || gun.offscreenShot { input.guns[index].auxiliaryA = true }
        }
    }
}

struct WiiRemoteAdapterImpl: GunAdapting {
    func adapt(_ input: inout ControllerInput) {
        WiiRemotePointer.press(input.guns, on: &input.pads)
    }
}

struct MoveAdapterImpl: GunAdapting {
    func adapt(_ input: inout ControllerInput) {
        MovePad.press(input.guns, on: &input.pads, analogs: &input.analogs)
    }
}
