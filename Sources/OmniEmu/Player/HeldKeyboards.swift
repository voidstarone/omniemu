import PlayerControl

/// Keeps count of what is held on each keyboard. One keyboard may report
/// through several devices.
struct HeldKeyboards<Device: Hashable> {
    private static var commandKeys: Set<Int> { [54, 55] }

    private var devices: [Device: (keyboard: KeyboardID, keys: Set<Int>)] = [:]

    /// By `NSEvent.keyCode`, for every keyboard there is.
    var keys: [KeyboardID: Set<Int>] {
        devices.values.reduce(into: [:]) { $0[$1.keyboard, default: []].formUnion($1.keys) }
    }

    mutating func add(_ device: Device, of keyboard: KeyboardID) {
        devices[device] = (keyboard, [])
    }

    mutating func remove(_ device: Device) {
        devices[device] = nil
    }

    /// Shortcuts are for the menus: what is pressed with Command is not the game's.
    mutating func change(_ key: Int, on device: Device, isDown: Bool) {
        if !isDown {
            devices[device]?.keys.remove(key)
        } else if ModifierKey(keyCode: key) != nil || devices.values.allSatisfy({ $0.keys.isDisjoint(with: Self.commandKeys) }) {
            devices[device]?.keys.insert(key)
        }
    }
}

/// The numbers macOS gives the keys, by those keyboards send (USB's keyboard
/// usage page).
enum KeyboardUsage {
    static func keyCode(of usage: UInt32) -> Int? { table[usage] }

    private static let table: [UInt32: Int] = {
        // From A, in the alphabet's order, then 1 to 9 and 0.
        let letters = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        let digits = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]
        // Return, Escape, Delete, Tab, Space, - = [ ] \ and its twin on
        // European keyboards, ; ' ` , . / and Caps Lock.
        let signs = [36, 53, 51, 48, 49, 27, 24, 33, 30, 42, 42, 41, 39, 50, 43, 47, 44, 57]
        let functions = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        // Print Screen, Scroll Lock, Pause, Insert, Home, Page Up, forward
        // Delete, End, Page Down, then right, left, down and up.
        let others = [105, 107, 113, 114, 115, 116, 117, 119, 121, 124, 123, 125, 126]
        // Num Lock / * - + Enter, 1 to 9, 0 and the decimal point, then the
        // key European keyboards have beside the left Shift key.
        let keypad = [71, 75, 67, 78, 69, 76, 83, 84, 85, 86, 87, 88, 89, 91, 92, 82, 65, 10]
        // Left Control, Shift, Option and Command, then the right ones.
        let modifiers = [59, 56, 58, 55, 62, 60, 61, 54]
        let run = letters + digits + signs + functions + others + keypad
        var table = Dictionary(uniqueKeysWithValues: run.enumerated().map { (UInt32($0) + 0x04, $1) })
        for (index, key) in modifiers.enumerated() { table[UInt32(index) + 0xE0] = key }
        table[0x67] = 81
        return table
    }()
}
