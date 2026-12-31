/// One of the connected gamepads. macOS tells no more about a pad than its
/// kind, so those of a kind are numbered.
public struct GamepadID: Codable, Hashable, Sendable {
    /// The kind of all driving wheels.
    public static let wheelKind = "wheel"
    /// The kind of all GameCube controllers.
    public static let gameCubeKind = "gameCube"

    /// What a pad is connected to, if not the Mac.
    public enum Place: String, Codable, Sendable {
        case tv
    }

    /// As `PlayerInputLayout.Device.gamepad` names it.
    public var kind: String
    /// Counted from 1 among the pads of its kind at that place.
    public var number: Int
    /// Nil for the Mac, as in choices saved before there were others.
    public var place: Place?

    public init(kind: String, number: Int, place: Place? = nil) {
        self.kind = kind
        self.number = number
        self.place = place
    }
}

/// One of a pad's two analog sticks.
public enum AnalogStick: String, Codable, CaseIterable, Sendable {
    case left, right
}

/// What a player was given to play with.
public enum InputDevice: Codable, Hashable, Sendable {
    /// With the keys, and what else, OmniEmu's settings lay out.
    case keyboard
    /// The mouse pushes a stick, to look around with; the keys around W A S D
    /// do the rest.
    case keyboardAndMouse(AnalogStick)
    /// One keyboard among several, with its keys as the settings lay them out.
    /// `keyboard` and `keyboardAndMouse` stand for all that nobody has to themselves.
    case oneKeyboard(KeyboardID)
    /// The same with a mouse, as `keyboardAndMouse` has it.
    case oneKeyboardAndMouse(KeyboardID, AnalogStick)
    case gamepad(GamepadID)
    case none

    /// Whether it is the keyboard that players share.
    public var usesKeyboard: Bool {
        switch self {
        case .keyboard, .keyboardAndMouse: true
        case .oneKeyboard, .oneKeyboardAndMouse, .gamepad, .none: false
        }
    }

    /// The keyboard they have to themselves, if any.
    public var ownKeyboard: KeyboardID? {
        switch self {
        case .oneKeyboard(let id), .oneKeyboardAndMouse(let id, _): id
        case .keyboard, .keyboardAndMouse, .gamepad, .none: nil
        }
    }

    /// The same on another keyboard of their own.
    public func moved(to keyboard: KeyboardID) -> InputDevice {
        switch self {
        case .oneKeyboard: .oneKeyboard(keyboard)
        case .oneKeyboardAndMouse(_, let stick): .oneKeyboardAndMouse(keyboard, stick)
        case .keyboard, .keyboardAndMouse, .gamepad, .none: self
        }
    }

    /// The same for games in which the mouse is a light gun.
    public var withoutMouse: InputDevice {
        switch self {
        case .keyboardAndMouse: .keyboard
        case .oneKeyboardAndMouse(let id, _): .oneKeyboard(id)
        case .keyboard, .oneKeyboard, .gamepad, .none: self
        }
    }

    /// Whether both take something only one player can have.
    public func clashes(with other: InputDevice) -> Bool {
        guard isPersonal else { return false }
        return self == other || (ownKeyboard != nil && ownKeyboard == other.ownKeyboard)
    }

    /// Whether only one player can have it.
    public var isPersonal: Bool {
        switch self {
        case .oneKeyboard, .oneKeyboardAndMouse, .gamepad: true
        case .keyboard, .keyboardAndMouse, .none: false
        }
    }

    /// The stick the mouse pushes, if any.
    public var mouseStick: AnalogStick? {
        switch self {
        case .keyboardAndMouse(let stick), .oneKeyboardAndMouse(_, let stick): stick
        case .keyboard, .oneKeyboard, .gamepad, .none: nil
        }
    }
}

/// Who plays with what, for the menu that changes it.
public struct PlayerDevices: Codable, Equatable, Sendable {
    /// The two sides of a keyboard.
    public static let playersPerKeyboard = 2

    public struct Gamepad: Codable, Equatable, Sendable {
        public var id: GamepadID
        public var name: String

        public init(id: GamepadID, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct Player: Codable, Equatable, Sendable {
        /// Counted from 1.
        public var number: Int
        /// Nil when nobody chose, and the player gets what is there.
        public var choice: InputDevice?
        /// What that comes to now; there may be both.
        public var gamepad: GamepadID?
        /// Whether they have the keyboard that players share.
        public var usesKeyboard: Bool
        /// The keyboard they have to themselves, while it is connected.
        public var keyboard: KeyboardID?
        /// Whether a mouse does something for them.
        public var usesMouse: Bool
        /// The mouse somebody chose for them; nil leaves it to the settings.
        public var mouseChoice: MouseID?
        /// The mouse they have to themselves, while it is connected.
        public var mouse: MouseID?
        /// The keys and mouse inputs by control, where they are not those of
        /// the settings: of a player who shares the keyboard or looks around
        /// with the mouse.
        public var specialKeys: [Int: Set<Int>]?

        public init(
            number: Int, choice: InputDevice? = nil, gamepad: GamepadID? = nil, usesKeyboard: Bool = false,
            keyboard: KeyboardID? = nil, usesMouse: Bool = false, mouseChoice: MouseID? = nil, mouse: MouseID? = nil,
            specialKeys: [Int: Set<Int>]? = nil
        ) {
            self.usesMouse = usesMouse
            self.mouseChoice = mouseChoice
            self.mouse = mouse
            self.number = number
            self.choice = choice
            self.gamepad = gamepad
            self.usesKeyboard = usesKeyboard
            self.keyboard = keyboard
            self.specialKeys = specialKeys
        }
    }

    public var players: [Player]
    public var gamepads: [Gamepad]
    /// All that are connected.
    public var keyboards: [ConnectedKeyboard]
    public var mice: [ConnectedMouse]
    /// False where the mouse is a light gun.
    public var takesMouse: Bool
    /// What the keyboard is to the game. The computer's own is the first
    /// player's.
    public var keyboard: KeyboardRole
    /// Set for a computer with a keyboard.
    public var computerKeyboard: ComputerKeyboard?
    /// Moving the mouse plays, so the pointer has to stay away.
    public var steersWithMouse: Bool

    public init(
        players: [Player] = [], gamepads: [Gamepad] = [], takesMouse: Bool = true, steersWithMouse: Bool = false,
        keyboard: KeyboardRole = .gamepad, computerKeyboard: ComputerKeyboard? = nil,
        keyboards: [ConnectedKeyboard] = [], mice: [ConnectedMouse] = []
    ) {
        self.mice = mice
        self.keyboards = keyboards
        self.keyboard = keyboard
        self.computerKeyboard = computerKeyboard
        self.takesMouse = takesMouse
        self.steersWithMouse = steersWithMouse
        self.players = players
        self.gamepads = gamepads
    }

    /// Whether somebody has a keyboard to themselves, so that each has to be
    /// read by itself.
    public var tellsKeyboardsApart: Bool { players.contains { $0.keyboard != nil } }

    /// The same for mice.
    public var tellsMiceApart: Bool { players.contains { $0.mouse != nil } }

    /// Whether players can have a mouse each. With only one there is nothing
    /// to tell apart, and a computer has one, which all of the Mac's move.
    public var offersMice: Bool { takesMouse && keyboard == .gamepad && mice.count > 1 }

    /// Whether the player can have the keyboard beside those who chose it.
    public func isKeyboardFree(for player: Int) -> Bool {
        switch keyboard {
        case .gamepad:
            players.filter { $0.number != player && $0.choice?.usesKeyboard == true }.count < Self.playersPerKeyboard
        case .computer: player == 1
        }
    }

    /// One mouse is for one player; several can be handed out. A computer's
    /// game reads the mouse itself.
    public func isMouseFree(for player: Int) -> Bool {
        takesMouse && keyboard == .gamepad
            && (offersMice || !players.contains { $0.number != player && $0.choice?.mouseStick != nil })
    }

    public func canAssign(_ device: InputDevice?, to player: Int) -> Bool {
        guard let device else { return true }
        // A computer never goes without its keyboard.
        if device == .none { return keyboard == .gamepad || player != 1 }
        // A computer has one, on which all of the Mac's type.
        if device.ownKeyboard != nil {
            return keyboard == .gamepad && (device.mouseStick == nil || isMouseFree(for: player))
        }
        return (!device.usesKeyboard || isKeyboardFree(for: player)) && (device.mouseStick == nil || isMouseFree(for: player))
    }

    /// What the player can be given, nil being whatever is there.
    public func options(for player: Int) -> [InputDevice?] {
        let keyboards: [InputDevice] = [.keyboard, .keyboardAndMouse(.right), .keyboardAndMouse(.left)]
        // With only one there is nothing to tell apart.
        let single: [InputDevice] = self.keyboards.count > 1 ? self.keyboards.flatMap {
            [.oneKeyboard($0.id), .oneKeyboardAndMouse($0.id, .right), .oneKeyboardAndMouse($0.id, .left)]
        } : []
        let devices = keyboards + single + gamepads.map { .gamepad($0.id) } + [InputDevice.none]
        return [nil] + devices.filter { canAssign($0, to: player) }
    }
}
