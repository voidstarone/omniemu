import Foundation
import PlayerControl

/// A key of the Mac's keyboard, by its place: the same key whatever the
/// keyboard's language.
///
/// Raw values are saved in layouts: do not change how they are written.
struct KeyInput: Hashable, Sendable, RawRepresentable, Codable {
    private static let prefix = "key"

    /// `NSEvent.keyCode`.
    let code: Int

    init(code: Int) {
        self.code = code
    }

    init?(rawValue: String) {
        let digits = rawValue.dropFirst(Self.prefix.count)
        guard rawValue.hasPrefix(Self.prefix), digits.allSatisfy(\.isNumber), let code = Int(digits) else { return nil }
        self.code = code
    }

    var rawValue: String { "\(Self.prefix)\(code)" }

    /// Command belongs to the menus, Caps Lock stays on, and the player needs
    /// some keys itself.
    var isBindable: Bool { ![54, 55, 57, 63].contains(code) && !PlayerInputLayout.reservedKeys.contains(code) }

    /// The layout a console controller starts with: the keys that do in the
    /// player what the gamepad's controls do.
    static func bindings(translating gamepad: PadBindings) -> PadBindings {
        gamepad.mapValues { inputs in
            var seen = Set<Int>()
            return inputs.compactMap(\.padControl)
                .flatMap { (PlayerInputLayout.standardKeys.sources[RetroPad($0).rawValue] ?? []).sorted() }
                .filter { seen.insert($0).inserted }
                .map { .key(KeyInput(code: $0)) }
        }
    }
}

extension PadReference {
    /// The Mac's keyboards and mice, which count as one here. Keyboards that
    /// players have to themselves are not among them. The made-up serial number
    /// makes it a device that only one player can have.
    static let keyboard = PadReference(
        vendorID: 0, productID: 0, serial: "keyboard", family: .standard, name: "Keyboard and Mouse", keyboardOnly: true
    )
}

extension ConnectedPad {
    static let keyboard = ConnectedPad(
        guid: String(repeating: "0", count: 32), name: PadReference.keyboard.name, serial: PadReference.keyboard.serial,
        type: 0, playerIndex: -1, isGamepad: false, isKeyboard: true
    )

    /// One keyboard by itself.
    static func keyboard(_ keyboard: ConnectedKeyboard) -> ConnectedPad {
        let unit = keyboard.id.unit
        let name = if case .external(let name) = keyboard.name { name } else { "Built-in Keyboard" }
        return ConnectedPad(
            guid: GunSDLIdentity.guid(
                vendorID: unit?.vendorID ?? 0, productID: unit?.productID ?? 0, version: 0, manufacturer: "", product: name
            ),
            // Never nil, as one keyboard is for one player.
            name: name, serial: keyboard.id.text, type: 0, playerIndex: -1, isGamepad: false, isKeyboard: true,
            keyboardID: keyboard.id
        )
    }
}

/// Adds the keyboard to the pads of emulators that take layouts for it: all
/// of them as one, then each.
struct KeyboardPadFinderImpl: PadFinder {
    let pads: PadFinder
    let keyboards: KeyboardListing

    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] {
        let pads = pads.pads(seenBy: emulator, executable: executable)
        return emulator.readsKeyboard ? pads + [.keyboard] + keyboards.keyboards().map(ConnectedPad.keyboard) : pads
    }
}
