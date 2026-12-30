import PlayerControl

/// Works out who plays with what: first those who were given a device, then
/// everyone else as the layouts from OmniEmu's settings have it.
public struct DeviceSeating: Equatable, Sendable {
    public struct Seat: Equatable, Sendable {
        /// Counted from 1.
        public let player: Int
        public var gamepad: GamepadID?
        /// The keys and mouse inputs that play for them.
        public var keyboard: PlayerInputLayout?
        /// The keyboard they are on, if they have one to themselves.
        public var ownKeyboard: KeyboardID?
        /// The mouse they use, if they have one to themselves.
        public var ownMouse: MouseID?
        /// The stick they push with the mouse, if they look around with it.
        public var mouseStick: AnalogStick?
    }

    /// At least one per player of the game. More pads than that still play:
    /// the number of players is not always known right.
    public let seats: [Seat]
    /// Whether two players have the same keyboard.
    public var isKeyboardShared: Bool { seats.filter { $0.keyboard != nil && $0.ownKeyboard == nil }.count > 1 }
    /// Those that belong to one player each.
    public var ownKeyboards: Set<KeyboardID> { Set(seats.compactMap(\.ownKeyboard)) }
    public var ownMice: Set<MouseID> { Set(seats.compactMap(\.ownMouse)) }

    /// - Parameters:
    ///   - choices: by player, counted from 1.
    ///   - mice: connected ones by player; they count for those who use a mouse.
    ///   - keyboard: nobody plays with one that is the computer's own.
    ///   - wheelsFirst: for games that are driven; the settings only know pads.
    public init(
        playerCount: Int, gamepads: [GamepadID], choices: [Int: InputDevice], layouts: [PlayerInputLayout],
        keyboard: KeyboardRole = .gamepad, connectedKeyboards: [KeyboardID] = [],
        mice: [Int: MouseID] = [:], wheelsFirst: Bool = false
    ) {
        var pads: [Int: GamepadID] = [:]
        for (player, choice) in choices.sorted(by: { $0.key < $1.key }) {
            if case .gamepad(let id) = choice, gamepads.contains(id), !pads.values.contains(id) { pads[player] = id }
        }
        if wheelsFirst {
            let wheels = gamepads.filter { $0.kind == GamepadID.wheelKind && !pads.values.contains($0) }
            for (wheel, player) in zip(wheels, (1...).lazy.filter { choices[$0] == nil }) { pads[player] = wheel }
        }
        let free = gamepads.filter { !pads.values.contains($0) }
        var kinds: [Int: String] = [:]
        for layout in layouts where choices[layout.player] == nil && pads[layout.player] == nil {
            if case .gamepad(let kind) = layout.device { kinds[layout.player - 1] = kind }
        }
        let taken = Set(choices.keys.map { $0 - 1 }).union(pads.keys.map { $0 - 1 })
        for (id, player) in zip(free, PadSeating.players(ofPads: free.map(\.kind), choices: kinds, taken: taken)) {
            pads[player + 1] = id
        }

        let own = keyboard == .computer ? [:] : Self.ownKeyboards(choices: choices, layouts: layouts, connected: connectedKeyboards)
        let keyboards = keyboard == .computer
            ? [:] : Self.keyboards(choices: choices, own: own, hasPad: { pads[$0] != nil }, layouts: layouts)
        let last = max(playerCount, 1, pads.keys.max() ?? 0, keyboards.keys.max() ?? 0)
        seats = (1...last).map {
            Seat(
                player: $0, gamepad: pads[$0], keyboard: keyboards[$0], ownKeyboard: own[$0],
                ownMouse: keyboards[$0]?.usesMouse == true ? mice[$0] : nil, mouseStick: choices[$0]?.mouseStick
            )
        }
    }

    /// Who has a keyboard to themselves, chosen ones first.
    private static func ownKeyboards(
        choices: [Int: InputDevice], layouts: [PlayerInputLayout], connected: [KeyboardID]
    ) -> [Int: KeyboardID] {
        var own: [Int: KeyboardID] = [:]
        func give(_ keyboard: KeyboardID, to player: Int) {
            if own[player] == nil, connected.contains(keyboard), !own.values.contains(keyboard) { own[player] = keyboard }
        }
        for (player, choice) in choices.sorted(by: { $0.key < $1.key }) {
            if let keyboard = choice.ownKeyboard { give(keyboard, to: player) }
        }
        for layout in layouts where choices[layout.player] == nil {
            if let keyboard = layout.keyboard { give(keyboard, to: layout.player) }
        }
        return own
    }

    private static func keyboards(
        choices: [Int: InputDevice], own ownKeyboards: [Int: KeyboardID], hasPad: (Int) -> Bool, layouts: [PlayerInputLayout]
    ) -> [Int: PlayerInputLayout] {
        let chosen = choices.filter { $0.value.usesKeyboard }.keys.sorted()
        let laidOut = layouts.filter { $0.device == .keyboard && $0.keyboard == nil && choices[$0.player] == nil }.map(\.player).sorted()
        // Unless somebody has it, the keyboard works for the first player
        // beside their pad. Without one they keep it, and share.
        let first = choices[1] == nil && ownKeyboards[1] == nil && laidOut.isEmpty && (chosen.isEmpty || !hasPad(1)) ? [1] : []
        let players = (chosen + laidOut + first).prefix(PlayerDevices.playersPerKeyboard).sorted()
        func keys(of player: Int) -> PlayerInputLayout {
            choices[player]?.mouseStick.map { PlayerInputLayout.mouseLook(with: $0).given(to: player) }
                ?? layouts.first { $0.device == .keyboard && $0.player == player } ?? .standardKeys.given(to: player)
        }
        let shared = players.map(keys)
        // On a keyboard of one's own nothing can clash.
        let own = ownKeyboards.map { ($0.key, keys(of: $0.key)) }
        return Dictionary(uniqueKeysWithValues: Array(zip(players, apart(shared, choices: choices))) + own)
    }

    /// Two players' keys, on a side each where they would clash. The keys
    /// beside the mouse stay, as they are on the left already.
    private static func apart(_ own: [PlayerInputLayout], choices: [Int: InputDevice]) -> [PlayerInputLayout] {
        guard own.count > 1, !own[0].allSources.isDisjoint(with: own[1].allSources) else { return own }
        func looks(_ layout: PlayerInputLayout) -> Bool { choices[layout.player]?.mouseStick != nil }
        if own.contains(where: looks) {
            return own.map { looks($0) ? $0 : .rightKeys.given(to: $0.player) }
        }
        return zip(own, [PlayerInputLayout.leftKeys, .rightKeys]).map { $1.given(to: $0.player) }
    }
}

private extension PlayerInputLayout {
    var allSources: Set<Int> { sources.values.reduce(into: []) { $0.formUnion($1) } }

    func given(to player: Int) -> PlayerInputLayout {
        PlayerInputLayout(player: player, device: device, sources: sources)
    }
}
