import Foundation
import PlayerControl

/// What a gamepad connected to the TV does, as the player reads it.
public struct StreamedPad: StreamedReport {
    public static let kind = StreamPacket.Kind.pad

    public let slot: Int
    /// As `GamepadID` names it.
    public let model: String
    public private(set) var input: PlayerInput
    private let report: PadReport

    public init?(_ packet: StreamPacket) {
        guard packet.kind == Self.kind else { return nil }
        self.init(bytes: Array(packet.payload))
    }

    init?(bytes: [UInt8]) {
        guard let report = PadReport(bytes: bytes) else { return nil }
        self.report = report
        slot = report.slot
        model = report.kind
        input = PlayerInput(buttons: JoypadState(mask: report.buttons))
        input.analog.left = report.left
        input.analog.right = report.right
        input.analog.leftTrigger = report.leftTrigger
        input.analog.rightTrigger = report.rightTrigger
    }

    var bytes: [UInt8] {
        var report = report
        report.buttons = input.buttons.mask
        report.left = input.analog.left
        report.right = input.analog.right
        report.leftTrigger = input.analog.leftTrigger
        report.rightTrigger = input.analog.rightTrigger
        return report.bytes
    }

    public static func == (one: StreamedPad, other: StreamedPad) -> Bool {
        one.slot == other.slot && one.model == other.model && one.input == other.input
    }

    public func holding(buttonsOf other: StreamedPad) -> StreamedPad {
        var pad = self
        pad.input.buttons = input.buttons.union(other.input.buttons)
        return pad
    }

    public var released: StreamedPad {
        var pad = self
        pad.input = PlayerInput()
        return pad
    }
}
