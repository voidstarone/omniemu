import Foundation
import LibretroPlayerLib
import PlayerControl

/// Reads everyone's pads and keys, as they were handed out in the player's
/// controls menu or else in OmniEmu's settings.
@MainActor
final class DeviceInput {
    /// Called when a pad came or went, or somebody got another device.
    var onChange: (() -> Void)?
    /// False while the pads play something elsewhere.
    var takesPads = true {
        didSet { if !takesPads { stopForces() } }
    }
    private let gamepads: GamepadReading & ForceFeeling
    private let layouts: [PlayerInputLayout]
    private let playerCount: Int
    /// False where the mouse is a light gun.
    private let takesMouse: Bool
    private let keyboard: KeyboardRole
    private let settings: PlayerSettings
    private let hardware: DeviceWatching
    /// For games that are driven.
    private let wheelsFirst: Bool
    /// Those players have by OmniEmu's settings.
    private let mice: [Int: MouseID]
    private var seating: DeviceSeating

    init(
        gamepads: GamepadReading & ForceFeeling, layouts: [PlayerInputLayout], playerCount: Int, takesMouse: Bool,
        keyboard: KeyboardRole, settings: PlayerSettings, hardware: DeviceWatching,
        mice: [Int: MouseID], wheelsFirst: Bool
    ) {
        self.wheelsFirst = wheelsFirst
        self.hardware = hardware
        self.mice = mice
        self.keyboard = keyboard
        self.takesMouse = takesMouse
        self.gamepads = gamepads
        self.layouts = layouts
        self.playerCount = playerCount
        self.settings = settings
        gamepads.refresh()
        seating = DeviceSeating(playerCount: playerCount, gamepads: [], choices: [:], layouts: [])
        seatEveryone()
        hardware.onChange = { [weak self] in self?.seatEveryone() }
    }

    /// The last player with something to play with.
    var lastPlayer: Int { seating.seats.last { $0.gamepad != nil || $0.keyboard != nil }?.player ?? 1 }

    /// macOS lists the pads a moment after the start.
    func waitForPads() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        refresh()
    }

    /// Looks for pads that came or went.
    func refresh() {
        if gamepads.refresh() { seatEveryone() }
    }

    /// - Parameter device: nil leaves the player to the settings.
    func assign(_ device: InputDevice?, to player: Int) {
        guard devices.canAssign(device, to: player) else { return }
        var choices = settings.devices
        // A pad plays for one, and so does a keyboard of one's own.
        if let device { choices = choices.filter { !$0.value.clashes(with: device) } }
        choices[player] = device
        settings.devices = choices
        seatEveryone()
    }

    /// - Parameter mouse: nil leaves the player to the settings.
    func assign(mouse: MouseID?, to player: Int) {
        var chosen = chosenMice
        if let mouse { chosen = chosen.filter { $0.value != mouse } }
        chosen[player] = mouse
        settings.mice = chosen
        seatEveryone()
    }

    /// They may be plugged in elsewhere than when they were chosen.
    private var chosenMice: [Int: MouseID] {
        settings.mice.merging(hardware.mice.map(\.id).matching(settings.mice)) { $1 }
    }

    /// The connected mice of those who have one to themselves; choices come
    /// before the settings.
    private var ownMice: [Int: MouseID] {
        guard takesMouse, keyboard == .gamepad else { return [:] }
        let connected = hardware.mice.map(\.id)
        let chosen = connected.matching(settings.mice)
        let left = connected.filter { !chosen.values.contains($0) }.matching(mice.filter { settings.mice[$0.key] == nil })
        return chosen.merging(left) { chosen, _ in chosen }
    }

    /// A console's gun games have no mouse to look around with, and a computer
    /// is never without its keyboard.
    private var choices: [Int: InputDevice] {
        var choices = settings.devices.mapValues { takesMouse ? $0 : $0.withoutMouse }
        // They may be plugged in elsewhere than when they were chosen.
        let own = choices.compactMapValues(\.ownKeyboard)
        for (player, id) in hardware.connected.map(\.id).matching(own) { choices[player] = choices[player]?.moved(to: id) }
        if keyboard == .computer, choices[1] == InputDevice.none { choices[1] = .keyboard }
        return choices
    }

    private func seatEveryone() {
        seating = DeviceSeating(
            playerCount: playerCount, gamepads: gamepads.connected.map(\.id), choices: choices, layouts: layouts,
            keyboard: keyboard, connectedKeyboards: hardware.connected.map(\.id), mice: ownMice,
            wheelsFirst: wheelsFirst
        )
        onChange?()
    }

    /// The mouse belongs to the game, and points nowhere.
    var steersWithMouse: Bool {
        takesMouse && (keyboard == .computer || seating.seats.contains { $0.keyboard?.usesMouseMotion == true })
    }

    var devices: PlayerDevices {
        let choices = choices, chosenMice = chosenMice
        return PlayerDevices(
            players: seating.seats.map { seat in
                PlayerDevices.Player(
                    number: seat.player, choice: choices[seat.player], gamepad: seat.gamepad,
                    usesKeyboard: (seat.keyboard != nil && seat.ownKeyboard == nil) || (keyboard == .computer && seat.player == 1),
                    keyboard: seat.ownKeyboard,
                    usesMouse: seat.keyboard?.usesMouse == true, mouseChoice: chosenMice[seat.player], mouse: seat.ownMouse,
                    specialKeys: (seating.isKeyboardShared && seat.ownKeyboard == nil) || seat.mouseStick != nil
                        ? seat.keyboard?.sources : nil
                )
            },
            gamepads: gamepads.connected,
            takesMouse: takesMouse,
            steersWithMouse: steersWithMouse,
            keyboard: keyboard, computerKeyboard: keyboard == .computer ? hardware.keyboard : nil,
            keyboards: hardware.connected, mice: hardware.mice
        )
    }

    /// Everyone's input, by player.
    func players(held: KeysAndMouse, sticksAreDpad: Bool) -> [PlayerInput] {
        let ownKeyboards = seating.ownKeyboards, ownMice = seating.ownMice
        return seating.seats.map { seat in
            let pad = seat.gamepad.flatMap { id in
                guard takesPads else { return nil }
                return gamepads.input(of: id, layout: layout(of: seat.player, for: id), sticksAreDpad: sticksAreDpad)
            } ?? PlayerInput()
            let held = seat.ownKeyboard.map { held.on($0) } ?? held.besides(ownKeyboards)
            let used = seat.ownMouse.map { held.on(mouse: $0) } ?? held.besides(mice: ownMice)
            guard let keys = seat.keyboard?.input(from: used) else { return pad }
            return pad.union(keys)
        }
    }

    /// Lets the player at `seat` feel the game's wheel; to be called every frame.
    func feel(_ forces: WheelForces, at seat: PlayerSeat) {
        guard takesPads, let pad = seat.own(of: seating.seats).first?.gamepad else { return }
        gamepads.feel(forces, on: pad)
    }

    /// Returns once all motors rest.
    func stopForces() { gamepads.stopForces() }

    /// Nil for a pad of another kind than was laid out.
    private func layout(of player: Int, for pad: GamepadID) -> PlayerInputLayout? {
        layouts.last { $0.player == player && $0.device == .gamepad(kind: pad.kind) }
    }
}
