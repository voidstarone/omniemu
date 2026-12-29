/// What one player's gamepad or keyboard does in the built-in player, handed
/// over on its command line. Controls go by the numbers libretro gives its
/// gamepad's buttons, with the stick directions after them: 16 to 19 are the
/// left stick's right, left, down and up, 20 to 23 the right one's.
public struct PlayerInputLayout: Equatable, Sendable {
    public enum Device: Equatable, Sendable {
        /// With the mouse. Sources are virtual key codes and `MouseSource`
        /// numbers.
        case keyboard
        /// Sources are the pad's own controls, by the same numbers. Its kind
        /// is all that tells pads apart.
        case gamepad(kind: String)
    }

    public static let option = "--input"
    public static let controls = 0 ..< 24
    /// Keys the player keeps for itself: Esc quits, Tab shows the controls.
    public static let reservedKeys: Set<Int> = [53, 48]

    /// Counted from 1.
    public let player: Int
    public let device: Device
    /// The one keyboard it is for; nil for all that nobody has to themselves.
    public let keyboard: KeyboardID?
    /// What works each control.
    public let sources: [Int: Set<Int>]

    public init(player: Int, device: Device, keyboard: KeyboardID? = nil, sources: [Int: Set<Int>]) {
        self.keyboard = keyboard
        self.player = player
        self.device = device
        self.sources = sources.filter { !$0.value.isEmpty }
    }

    /// The keys nobody changed: arrows for the d-pad and the left stick, Z X
    /// A S for the buttons, Q W E R for the shoulders and triggers, I J K L
    /// for the right stick, C and V to press the sticks, Return for Start and
    /// right Shift for Select.
    public static let standardKeys = PlayerInputLayout(player: 1, device: .keyboard, sources: [
        0: [6], 8: [7], 1: [0], 9: [1],
        10: [12], 11: [13], 12: [14], 13: [15], 14: [8], 15: [9],
        2: [60], 3: [36],
        4: [126], 5: [125], 6: [123], 7: [124],
        19: [126], 18: [125], 17: [123], 16: [124],
        23: [34], 22: [40], 21: [38], 20: [37],
    ])

    /// The two sides of a keyboard two players share. There is no room for
    /// a right stick. W A S D move, F G R T are the buttons, Q E Z X the
    /// shoulders and triggers, 1 and 2 Select and Start.
    public static let leftKeys = PlayerInputLayout(player: 1, device: .keyboard, sources: [
        4: [13], 5: [1], 6: [0], 7: [2], 19: [13], 18: [1], 17: [0], 16: [2],
        0: [3], 8: [5], 1: [15], 9: [17],
        10: [12], 11: [14], 12: [6], 13: [7],
        2: [18], 3: [19],
    ])

    /// The mouse looks around by pushing `stick`, W A S D move with the other
    /// one and the d-pad, and the clicks are the shoulders games shoot and aim
    /// with. None of it is among `rightKeys`, so another player can have those.
    public static func mouseLook(with stick: AnalogStick) -> PlayerInputLayout {
        let (look, move) = stick == .right ? (20, 16) : (16, 20)
        return PlayerInputLayout(player: 1, device: .keyboard, sources: [
            look: [MouseSource.right.number], look + 1: [MouseSource.left.number],
            look + 2: [MouseSource.down.number], look + 3: [MouseSource.up.number],
            move: [2], move + 1: [0], move + 2: [1], move + 3: [13],
            4: [13], 5: [1], 6: [0], 7: [2],
            0: [49], 8: [8], 1: [15], 9: [3],
            10: [MouseSource.button(1).number], 11: [MouseSource.button(0).number], 12: [12], 13: [14],
            14: [56], 15: [MouseSource.button(2).number],
            2: [18], 3: [19],
        ])
    }

    /// The arrows move, K L I O are the buttons, U P J and the key right of
    /// L the shoulders and triggers, right Shift and Return Select and Start.
    public static let rightKeys = PlayerInputLayout(player: 2, device: .keyboard, sources: [
        4: [126], 5: [125], 6: [123], 7: [124], 19: [126], 18: [125], 17: [123], 16: [124],
        0: [40], 8: [37], 1: [34], 9: [31],
        10: [32], 11: [35], 12: [38], 13: [41],
        2: [60], 3: [36],
    ])
}

/// Written as "1:keyboard:0=6;8=7,9", "1:keyboard-builtin:0=6" or
/// "2:pad-dualSense:0=8".
extension PlayerInputLayout {
    private static let keyboardName = "keyboard"
    private static let oneKeyboardPrefix = "keyboard-"
    private static let padPrefix = "pad-"

    public var arguments: [String] {
        let name = switch device {
        case .keyboard: keyboard.map { Self.oneKeyboardPrefix + $0.text } ?? Self.keyboardName
        case .gamepad(let kind): Self.padPrefix + kind
        }
        let pairs = sources.sorted { $0.key < $1.key }.map { control, sources in
            "\(control)=" + sources.sorted().map(String.init).joined(separator: ",")
        }
        return [Self.option, "\(player):\(name):" + pairs.joined(separator: ";")]
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let player = Int(parts[0]), player > 0 else { return nil }
        let device: Device
        var keyboard: KeyboardID?
        if parts[1] == Self.keyboardName {
            device = .keyboard
        } else if parts[1].hasPrefix(Self.oneKeyboardPrefix) {
            guard let id = KeyboardID(text: String(parts[1].dropFirst(Self.oneKeyboardPrefix.count))) else { return nil }
            device = .keyboard
            keyboard = id
        } else if parts[1].hasPrefix(Self.padPrefix) {
            device = .gamepad(kind: String(parts[1].dropFirst(Self.padPrefix.count)))
        } else {
            return nil
        }
        var sources: [Int: Set<Int>] = [:]
        for pair in parts[2].split(separator: ";") {
            let sides = pair.split(separator: "=")
            guard sides.count == 2, let control = Int(sides[0]), Self.controls.contains(control) else { return nil }
            let numbers = sides[1].split(separator: ",")
            let known = numbers.compactMap { Int($0) }
            guard known.count == numbers.count else { return nil }
            sources[control] = Set(known)
        }
        self.init(player: player, device: device, keyboard: keyboard, sources: sources)
    }
}
