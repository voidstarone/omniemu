/// What a gamepad connected to the TV does, as the TV app tells.
/// `TVApp/src/pad.h` and `Pad.kt` in the Android app are the other end;
/// change them together.
public struct PadReport: Equatable, Sendable {
    public static let slots = 1 ... 8
    private static let size = 14
    /// By the number the TV sends.
    private static let kinds = ["standard", "dualShock4", "dualSense", GamepadID.gameCubeKind]

    /// Counted from 1.
    public let slot: Int
    /// As `GamepadID` names it.
    public let kind: String
    /// A bit for each button, in libretro's order.
    public var buttons: UInt16
    /// From -1 to 1, right and up being positive.
    public var left: SIMD2<Float>
    public var right: SIMD2<Float>
    /// From 0 to 1.
    public var leftTrigger: Float
    public var rightTrigger: Float

    /// [slot, kind, buttons(2), left x(2), left y(2), right x(2),
    /// right y(2), left trigger, right trigger]
    public init?(bytes: [UInt8]) {
        guard bytes.count >= Self.size, Self.slots.contains(Int(bytes[0])) else { return nil }
        func word(_ offset: Int) -> UInt16 { UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8 }
        func axis(_ offset: Int) -> Float { max(Float(Int16(bitPattern: word(offset))) / 32767, -1) }
        slot = Int(bytes[0])
        // A newer TV app may know more of them.
        kind = Self.kinds.indices.contains(Int(bytes[1])) ? Self.kinds[Int(bytes[1])] : Self.kinds[0]
        buttons = word(2)
        left = SIMD2(axis(4), axis(6))
        right = SIMD2(axis(8), axis(10))
        leftTrigger = Float(bytes[12]) / 255
        rightTrigger = Float(bytes[13]) / 255
    }

    /// Written as hexadecimal digits.
    public init?(hex: some StringProtocol) {
        let digits = hex.compactMap(\.hexDigitValue)
        guard digits.count == hex.count, digits.count.isMultiple(of: 2) else { return nil }
        self.init(bytes: stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) })
    }

    public var bytes: [UInt8] {
        func word(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
        func axis(_ value: Float) -> [UInt8] { word(UInt16(bitPattern: Int16((value * 32767).rounded()))) }
        return [UInt8(slot), UInt8(Self.kinds.firstIndex(of: kind) ?? 0)] + word(buttons)
            + axis(left.x) + axis(left.y) + axis(right.x) + axis(right.y)
            + [leftTrigger, rightTrigger].map { UInt8(($0 * 255).rounded()) }
    }
}
