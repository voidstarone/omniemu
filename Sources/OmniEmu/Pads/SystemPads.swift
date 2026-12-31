import HIDAccess
import Foundation
import GameController
import IOKit.hid
import PlayerControl

/// A pad as Apple's Game Controller framework names it.
struct SystemPad: Equatable, Sendable {
    let name: String
    let family: PadFamily
}

/// The pads of emulators that read them through Apple's framework.
@MainActor
protocol SystemPads {
    var connected: [SystemPad] { get }
}

struct SystemPadsImpl: SystemPads {
    var connected: [SystemPad] {
        GCController.controllers().compactMap { controller in
            guard let pad = controller.extendedGamepad, let name = controller.vendorName else { return nil }
            return SystemPad(name: name, family: PadFamily(pad))
        }
    }
}

extension [SystemPad] {
    /// The framework's name for a pad, nil unless exactly one pad has it.
    /// The framework gives no ids, so a pad is recognized by its kind, and
    /// by name where several of a kind are connected.
    func uniqueName(of pad: ConnectedPad) -> String? {
        let family = filter { $0.family == pad.reference.family }
        let named = family.filter { $0.name == pad.name }
        guard let name = (named.isEmpty && family.count == 1 ? family : named).first?.name,
              filter({ $0.name == name }).count == 1 else { return nil }
        return name
    }
}

extension PadFamily {
    init(_ pad: GCExtendedGamepad) {
        switch pad {
        case is GCDualSenseGamepad: self = .dualSense
        case is GCDualShockGamepad: self = .dualShock4
        default: self = .standard
        }
    }
}

/// Lists the pads of the HID system, which knows their serial numbers.
protocol HIDPadListing: Sendable {
    /// The order means nothing, and neither do player numbers.
    func attached() -> [ConnectedPad]
}

extension ConnectedPad {
    /// A pad of which only the kind is known.
    init(family: PadFamily) {
        let (vendorID, productID) = switch family {
        case .dualShock4: (0x054C, 0x09CC)
        case .dualSense: (0x054C, 0x0CE6)
        case .gameCube: (GameCubeAdapter.vendorID, GameCubeAdapter.productID)
        case .standard: (0, 0)
        }
        self = SystemPadFinderImpl.pad(
            vendorID: vendorID, productID: productID, version: 0, manufacturer: "",
            product: String(localized: family.model.displayName), serial: nil, type: family.sdlType
        )
    }

    /// A gamepad that is not connected to the Mac now.
    init(away pad: PadReference) {
        self = SystemPadFinderImpl.pad(
            vendorID: pad.vendorID, productID: pad.productID, version: 0, manufacturer: "",
            product: pad.name, serial: pad.serial, type: pad.family.sdlType
        )
    }
}

/// Also for emulators without an SDL library to ask.
struct SystemPadFinderImpl: PadFinder, HIDPadListing {
    /// Lists only what Apple's framework takes for a controller.
    let devices: HIDDeviceListing

    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { attached() }

    func attached() -> [ConnectedPad] {
        devices.devices(matching: [.usage(kHIDUsage_GD_GamePad), .usage(kHIDUsage_GD_Joystick)]).map {
            Self.pad(
                vendorID: $0.vendorID, productID: $0.productID, version: $0.version, manufacturer: $0.manufacturer ?? "",
                product: $0.name ?? "Gamepad", serial: $0.serial
            )
        }
    }

    /// - Parameter type: `SDL_GamepadType`, where the ids do not tell.
    static func pad(
        vendorID: Int, productID: Int, version: Int, manufacturer: String, product: String, serial: String?, type: Int = 0
    ) -> ConnectedPad {
        ConnectedPad(
            guid: GunSDLIdentity.guid(
                vendorID: vendorID, productID: productID, version: version, manufacturer: manufacturer, product: product
            ),
            name: product, serial: serial,
            type: sonyTypes[vendorID << 16 | productID] ?? type, playerIndex: -1, isGamepad: true
        )
    }

    /// `SDL_GamepadType` of the pads with a model of their own.
    private static let sonyTypes = [
        0x054C_05C4: 5, 0x054C_09CC: 5, 0x054C_0BA0: 5, 0x054C_0CE6: 6, 0x054C_0DF2: 6,
    ]
}
