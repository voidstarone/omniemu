import Foundation

/// An input of a wheel, as its HID report names it.
public enum WheelElement: Hashable, Sendable {
    /// By HID usage: of the generic desktop page, or that of vehicles.
    case axis(UInt32), vehicleAxis(UInt32)
    /// Counted from 0.
    case button(Int)
    case hat
}

/// What is known about a make of driving wheel: which of its inputs do what.
public struct WheelModel: Equatable, Sendable {
    typealias Axes = (gas: UInt32, brake: UInt32)

    /// HID usages.
    private enum Axis {
        static let y: UInt32 = 0x31, z: UInt32 = 0x32, rx: UInt32 = 0x33, ry: UInt32 = 0x34, rz: UInt32 = 0x35
    }
    static let steeringUsage: UInt32 = 0xC8, gasUsage: UInt32 = 0xC4, brakeUsage: UInt32 = 0xC5

    let gas: Set<WheelElement>
    let brake: Set<WheelElement>
    /// Old wheels have both pedals on one axis, which rests in the middle.
    let sharesPedalAxis: Bool
    /// Whether a pedal let go reads highest; nil where that is not known.
    let pedalsRestHigh: Bool?
    /// From all the way left to all the way right, in degrees.
    let range: Double
    let buttons: [Int: JoypadButton]
    /// The buttons that are the gears of a separate shifter, from first gear.
    let gears: ClosedRange<Int>?
    /// Whether its motor takes `LogitechForceCommands`.
    public private(set) var takesLogitechForces = false

    static let steering: Set<WheelElement> = [.axis(0x30), .vehicleAxis(steeringUsage)]

    private init(
        axes: Axes, range: Double = 900, sharesPedalAxis: Bool = false, pedalsRestHigh: Bool? = nil,
        buttons: [Int: JoypadButton], gears: ClosedRange<Int>? = nil
    ) {
        self.pedalsRestHigh = pedalsRestHigh
        gas = [.axis(axes.gas), .vehicleAxis(Self.gasUsage)]
        brake = [.axis(axes.brake), .vehicleAxis(Self.brakeUsage)]
        self.range = range
        self.sharesPedalAxis = sharesPedalAxis
        self.buttons = buttons
        self.gears = gears
    }

    /// Nil for a device that is no wheel, such as a flight stick.
    /// - Parameters:
    ///   - release: of the device, as USB has it.
    ///   - steers: whether it calls one of its axes a steering wheel's.
    public init?(vendorID: Int, productID: Int, release: Int = 0, name: String, steers: Bool) {
        switch (vendorID, productID) {
        case (Self.logitech, 0xC294): self = Self.oldLogitech(range: 200)
        case (Self.logitech, 0xC298): self = Self.oldLogitech(range: 900)
        case (Self.logitech, 0xC29A): self = Self.logitechWheel((Axis.y, Axis.z), Self.playStationButtons)
        case (Self.logitech, 0xC262), (Self.logitech, 0xC26E): self = Self.logitechWheel((Axis.y, Axis.z), Self.xboxButtons, gears: Self.shifter)
        case (Self.logitech, 0xC268): self = Self.logitechWheel((Axis.rx, Axis.ry), Self.playStationButtons)
        case (Self.logitech, 0xC272): self = Self.logitechWheel((Axis.rx, Axis.ry), Self.xboxButtons)
        case (Self.logitech, 0xC299), (Self.logitech, 0xC29B), (Self.logitech, 0xC24F), (Self.logitech, 0xC266):
            self = Self.logitechWheel((Axis.z, Axis.rz), Self.playStationButtons, gears: Self.shifter)
        default:
            guard steers || Self.names.contains(where: { name.localizedCaseInsensitiveContains($0) }) else { return nil }
            self = vendorID == Self.thrustmaster ? Self.thrustmasterWheel : Self.unknown
        }
        // The Formula Force EX passes for a Driving Force, but centres otherwise.
        takesLogitechForces = vendorID == Self.logitech && Self.logitechForces.contains(productID)
            && !(productID == 0xC294 && release == 0x2100)
    }

    private static let logitechForces: Set<Int> = [0xC294, 0xC298, 0xC299, 0xC29A, 0xC29B, 0xC24F, 0xC266]
    private static let logitech = 0x046D, thrustmaster = 0x044F
    private static let names = ["wheel", "racing", "driving force", "T150", "T300", "T248", "T128", "T500", "TMX", "TX RW", "T-GT", "ClubSport", "CSL DD"]

    /// Shift paddles are the shoulder buttons. The buttons that press the
    /// sticks are left out: arcade cores have the operator's switches there.
    private static let playStationButtons: [Int: JoypadButton] = [
        0: .b, 1: .y, 2: .a, 3: .x, 4: .r, 5: .l, 8: .select, 9: .start,
    ]
    private static let xboxButtons: [Int: JoypadButton] = [
        0: .b, 1: .a, 2: .y, 3: .x, 4: .r, 5: .l, 6: .start, 7: .select,
    ]
    /// The gears of Logitech's own shifter.
    private static let shifter = 12 ... 17

    private static func logitechWheel(_ axes: Axes, _ buttons: [Int: JoypadButton], gears: ClosedRange<Int>? = nil) -> WheelModel {
        WheelModel(axes: axes, pedalsRestHigh: true, buttons: buttons, gears: gears)
    }
    private static let unknown = WheelModel(axes: (Axis.z, Axis.rz), buttons: playStationButtons)
    /// What Logitech's wheels up to the G27 also pass for until told otherwise.
    private static func oldLogitech(range: Double) -> WheelModel {
        WheelModel(axes: (Axis.y, Axis.y), range: range, sharesPedalAxis: true, buttons: playStationButtons)
    }
    private static let thrustmasterWheel = WheelModel(axes: (Axis.rz, Axis.y), buttons: [
        0: .l, 1: .r, 2: .x, 3: .y, 4: .a, 5: .b, 8: .select, 9: .start,
    ])
}

/// How a wheel and its pedals stand, put together from what it reports.
public struct DrivingWheel: Sendable {
    /// How far from the middle an arcade cabinet's wheel turns, in degrees.
    /// Wheels for home turn much further, which would make every bend slow.
    public static let lock = 135.0
    /// How far it is turned before it counts as a button.
    private static let steeringThreshold: Float = 0.5
    /// How far a pedal is down before it does.
    private static let pedalThreshold: Float = 0.5

    /// Where an axis is, from 0 to 1, and which end of it is a pedal let go.
    private struct Axis {
        /// Some wheels have their pedals in the middle until they are first
        /// touched, so there it says nothing.
        private static let unclear = 0.25 ... 0.75
        private let known: Bool?
        private var restsHigh: Bool?
        private(set) var value = 0.5

        /// - Parameter known: which end that is, if the make tells; else it is
        ///   the one nearer to the first report, before a foot has got far.
        init(restsHigh known: Bool?) { self.known = known }

        mutating func move(to value: Double) {
            self.value = value
            if restsHigh == nil, !Self.unclear.contains(value) { restsHigh = known ?? (value > 0.5) }
        }

        /// How far a pedal is down.
        var push: Double { restsHigh.map { $0 ? 1 - value : value } ?? 0 }
    }

    private let model: WheelModel
    private var axes: [WheelElement: Axis] = [:]
    private var pressed: Set<Int> = []
    private var hat = JoypadState()
    private var shifter = GearShifter()

    public init(model: WheelModel) { self.model = model }

    /// - Parameter range: of the values this input can have.
    public mutating func take(_ value: Int, of element: WheelElement, range: ClosedRange<Int>) {
        switch element {
        case .axis, .vehicleAxis:
            guard range.lowerBound < range.upperBound else { return }
            let place = Double(value - range.lowerBound) / Double(range.upperBound - range.lowerBound)
            axes[element, default: Axis(restsHigh: model.pedalsRestHigh)].move(to: min(max(place, 0), 1))
        case .button(let number):
            if value == 0 { pressed.remove(number) } else { pressed.insert(number) }
            if let gears = model.gears { shifter.gear = gears.first(where: pressed.contains).map { $0 - gears.lowerBound + 1 } }
        case .hat:
            // Clockwise from up in eight steps; anything else is let go.
            let step = range.contains(value) ? value - range.lowerBound : -1
            hat = JoypadState(Self.hatButtons.indices.contains(step) ? Self.hatButtons[step] : [])
        }
    }

    private static let hatButtons: [Set<JoypadButton>] = [
        [.up], [.up, .right], [.right], [.down, .right], [.down], [.down, .left], [.left], [.up, .left],
    ]

    /// As a gamepad: the left stick steers and the triggers are the pedals.
    /// Asked for once a frame.
    /// - Parameter steersDpad: for consoles without sticks.
    public mutating func nextInput(steersDpad: Bool) -> PlayerInput {
        var input = PlayerInput(buttons: hat)
        input.analog.left.x = steering
        (input.analog.rightTrigger, input.analog.leftTrigger) = pedals
        for (number, button) in model.buttons where pressed.contains(number) { input.buttons[button] = true }
        if input.analog.rightTrigger > Self.pedalThreshold { input.buttons[.r2] = true }
        if input.analog.leftTrigger > Self.pedalThreshold { input.buttons[.l2] = true }
        if let shift = shifter.next() { input.buttons[shift] = true }
        if steersDpad, abs(steering) > Self.steeringThreshold { input.buttons[steering < 0 ? .left : .right] = true }
        return input
    }

    private var steering: Float {
        guard let axis = WheelModel.steering.lazy.compactMap({ axes[$0] }).first else { return 0 }
        return Float(min(max((axis.value - 0.5) * model.range / Self.lock, -1), 1))
    }

    private var pedals: (gas: Float, brake: Float) {
        func axis(_ elements: Set<WheelElement>) -> Axis? { elements.lazy.compactMap { axes[$0] }.first }
        guard model.sharesPedalAxis else { return (Float(axis(model.gas)?.push ?? 0), Float(axis(model.brake)?.push ?? 0)) }
        let push = ((axis(model.gas)?.value ?? 0.5) - 0.5) * 2
        return (Float(max(-push, 0)), Float(max(push, 0)))
    }
}

/// A shifter with a place for each gear, for games whose own goes up and down:
/// one press for every gear between.
struct GearShifter: Sendable {
    /// Counted from 1; nil in neutral, which is passed on the way.
    var gear: Int? {
        didSet {
            guard let gear else { return }
            if let last { waiting += gear - last }
            last = gear
        }
    }
    private var last: Int?
    /// Presses still to do, up being positive.
    private var waiting = 0
    private var pressing: JoypadButton?
    private var frames = 0

    /// Long enough for a game to notice, and as long let go.
    private static let pressFrames = 5

    /// The button to hold this frame, if any.
    mutating func next() -> JoypadButton? {
        if frames == 0 {
            guard waiting != 0 else { return nil }
            pressing = waiting > 0 ? .r : .l
            waiting -= waiting.signum()
            frames = Self.pressFrames * 2
        }
        frames -= 1
        return frames >= Self.pressFrames ? pressing : nil
    }
}
