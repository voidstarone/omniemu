import Foundation

/// A physical gun the HID pipeline attached, with the identity the LED
/// ambience controller needs to find the gun's serial port and player.
struct GunAttachEvent: Equatable, Sendable {
    let id: UInt64
    let name: String
    let pid: Int32
    let locationID: UInt64?
    let player: Int?
}

/// A physical gun the HID pipeline removed.
struct GunDetachEvent: Equatable, Sendable {
    let id: UInt64
    let pid: Int32
    let locationID: UInt64?
}

/// A trigger press on a tracked gun. Delivered on every press, not only
/// when a consumer polls, so it fires even outside cabinet mode.
struct GunTriggerEvent: Equatable, Sendable {
    let id: UInt64
    let pid: Int32
    let player: Int?
}
