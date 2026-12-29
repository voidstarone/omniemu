import CLibretro

/// What the keyboard and mouse of an emulated computer do in one frame.
public struct ComputerInput: Equatable, Sendable {
    /// Held, by libretro's key numbers.
    var keys: Set<UInt32> = []
    /// Steps the mouse moved, right and down being positive.
    var movement = SIMD2<Int>()
    /// As macOS numbers them: left, right, middle.
    var mouseButtons: Set<Int> = []

    public init() {}

    public init(_ held: KeysAndMouse) {
        keys = Set(held.keys.compactMap(ComputerKeys.key))
        movement = held.motion.steps
        mouseButtons = held.mouseButtons
    }

    func mouseValue(forID id: UInt32) -> Int16 {
        switch Int32(bitPattern: id) {
        case RETRO_DEVICE_ID_MOUSE_X: Int16(clamping: movement.x)
        case RETRO_DEVICE_ID_MOUSE_Y: Int16(clamping: movement.y)
        case RETRO_DEVICE_ID_MOUSE_LEFT: mouseButtons.contains(0) ? 1 : 0
        case RETRO_DEVICE_ID_MOUSE_RIGHT: mouseButtons.contains(1) ? 1 : 0
        case RETRO_DEVICE_ID_MOUSE_MIDDLE: mouseButtons.contains(2) ? 1 : 0
        default: 0
        }
    }
}

/// The Mac's keys by libretro's numbers. By place, as the emulated computer
/// has a keyboard layout of its own.
enum ComputerKeys {
    /// Nil for keys other computers lack, Command among them: the player's
    /// own shortcuts use it.
    static func key(_ macKeyCode: Int) -> UInt32? { table[macKeyCode]?.rawValue }

    /// What libretro calls the modifiers among `keys`.
    static func modifiers(of keys: Set<UInt32>) -> UInt16 {
        [
            (RETROKMOD_SHIFT, [RETROK_LSHIFT, RETROK_RSHIFT]),
            (RETROKMOD_CTRL, [RETROK_LCTRL, RETROK_RCTRL]),
            (RETROKMOD_ALT, [RETROK_LALT, RETROK_RALT]),
        ].reduce(0) { held, modifier in
            keys.isDisjoint(with: modifier.1.map(\.rawValue)) ? held : held | UInt16(modifier.0.rawValue)
        }
    }

    private static let table: [Int: retro_key] = [
        0: RETROK_a, 11: RETROK_b, 8: RETROK_c, 2: RETROK_d, 14: RETROK_e, 3: RETROK_f, 5: RETROK_g,
        4: RETROK_h, 34: RETROK_i, 38: RETROK_j, 40: RETROK_k, 37: RETROK_l, 46: RETROK_m, 45: RETROK_n,
        31: RETROK_o, 35: RETROK_p, 12: RETROK_q, 15: RETROK_r, 1: RETROK_s, 17: RETROK_t, 32: RETROK_u,
        9: RETROK_v, 13: RETROK_w, 7: RETROK_x, 16: RETROK_y, 6: RETROK_z,
        29: RETROK_0, 18: RETROK_1, 19: RETROK_2, 20: RETROK_3, 21: RETROK_4, 23: RETROK_5, 22: RETROK_6,
        26: RETROK_7, 28: RETROK_8, 25: RETROK_9,
        27: RETROK_MINUS, 24: RETROK_EQUALS, 33: RETROK_LEFTBRACKET, 30: RETROK_RIGHTBRACKET,
        42: RETROK_BACKSLASH, 41: RETROK_SEMICOLON, 39: RETROK_QUOTE, 43: RETROK_COMMA, 47: RETROK_PERIOD,
        44: RETROK_SLASH, 50: RETROK_BACKQUOTE,
        // The key European keyboards have beside the left Shift key.
        10: RETROK_OEM_102,
        36: RETROK_RETURN, 48: RETROK_TAB, 49: RETROK_SPACE, 51: RETROK_BACKSPACE, 53: RETROK_ESCAPE,
        56: RETROK_LSHIFT, 60: RETROK_RSHIFT, 59: RETROK_LCTRL, 62: RETROK_RCTRL, 58: RETROK_LALT, 61: RETROK_RALT,
        123: RETROK_LEFT, 124: RETROK_RIGHT, 125: RETROK_DOWN, 126: RETROK_UP,
        // Help is where other keyboards have Insert.
        114: RETROK_INSERT, 117: RETROK_DELETE, 115: RETROK_HOME, 119: RETROK_END,
        116: RETROK_PAGEUP, 121: RETROK_PAGEDOWN,
        122: RETROK_F1, 120: RETROK_F2, 99: RETROK_F3, 118: RETROK_F4, 96: RETROK_F5, 97: RETROK_F6,
        98: RETROK_F7, 100: RETROK_F8, 101: RETROK_F9, 109: RETROK_F10, 103: RETROK_F11, 111: RETROK_F12,
        // Where a PC has Print Screen, Scroll Lock and Pause.
        105: RETROK_PRINT, 107: RETROK_SCROLLOCK, 113: RETROK_PAUSE,
        82: RETROK_KP0, 83: RETROK_KP1, 84: RETROK_KP2, 85: RETROK_KP3, 86: RETROK_KP4, 87: RETROK_KP5,
        88: RETROK_KP6, 89: RETROK_KP7, 91: RETROK_KP8, 92: RETROK_KP9, 65: RETROK_KP_PERIOD,
        75: RETROK_KP_DIVIDE, 67: RETROK_KP_MULTIPLY, 78: RETROK_KP_MINUS, 69: RETROK_KP_PLUS,
        76: RETROK_KP_ENTER, 71: RETROK_NUMLOCK,
    ]
}
