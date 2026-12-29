import IOKit.hid
import PlayerControl

/// What a mouse reports, in the terms of its HID descriptor.
enum MouseEvent: Equatable {
    case button(Int, isDown: Bool)
    case move(SIMD2<Int>)

    /// Nil for wheels, and for tablets and light guns, which tell a place, not
    /// a movement.
    init?(usagePage: UInt32, usage: UInt32, value: Int, isRelative: Bool) {
        switch (Int(usagePage), Int(usage)) {
        case (kHIDPage_Button, 1...): self = .button(Int(usage) - 1, isDown: value != 0)
        case (kHIDPage_GenericDesktop, kHIDUsage_GD_X) where isRelative: self = .move(SIMD2(value, 0))
        case (kHIDPage_GenericDesktop, kHIDUsage_GD_Y) where isRelative: self = .move(SIMD2(0, value))
        default: return nil
        }
    }
}

/// Keeps count of what is held on each mouse, and how far it moved. One mouse
/// may report through several devices.
struct HeldMice<Device: Hashable> {
    private var devices: [Device: (mouse: MouseID, buttons: Set<Int>)] = [:]
    private var moves: [MouseID: SIMD2<Int>] = [:]

    /// For every mouse there is.
    var buttons: [MouseID: Set<Int>] {
        devices.values.reduce(into: [:]) { $0[$1.mouse, default: []].formUnion($1.buttons) }
    }

    var hasMoved: Bool { !moves.isEmpty }

    mutating func add(_ device: Device, of mouse: MouseID) {
        devices[device] = (mouse, [])
    }

    mutating func remove(_ device: Device) {
        devices[device] = nil
    }

    mutating func take(_ event: MouseEvent, from device: Device) {
        guard let mouse = devices[device]?.mouse else { return }
        switch event {
        case .button(let button, isDown: true): devices[device]?.buttons.insert(button)
        case .button(let button, isDown: false): devices[device]?.buttons.remove(button)
        case .move(let step): if step != .zero { moves[mouse, default: .zero] &+= step }
        }
    }

    /// How far each moved since the last time.
    mutating func takeMoves() -> [MouseID: SIMD2<Int>] {
        defer { moves = [:] }
        return moves
    }
}
