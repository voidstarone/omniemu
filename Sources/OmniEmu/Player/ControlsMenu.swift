import AppKit
import PlayerControl

/// Lists the players and gives each something to play with.
final class ControlsMenu: LiveMenu {
    static var pointerHelp: String { String(localized: "Control + Option shows the controls and releases the pointer") }

    private let keyNames: KeyNaming

    init(player: PlayerControlling, keyNames: KeyNaming) {
        self.keyNames = keyNames
        super.init(title: String(localized: "Controls"), player: player)
    }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        let devices = player.devices
        let players = devices.players.map { person in
            let item = NSMenuItem(
                title: String(localized: "Player \(person.number): \(Self.current(of: person, in: devices))"),
                action: nil, keyEquivalent: ""
            )
            let submenu = NSMenu(title: item.title)
            submenu.items = choices(for: person, in: devices, player: player)
            item.submenu = submenu
            return item
        } + motors(of: player)
        if player.isInputBlocked {
            return players + [
                .separator(),
                ActionItem(String(localized: "Allow Input Monitoring to Tell Keyboards and Mice Apart…")) { [weak player] in player?.allowInput() },
            ]
        }
        guard devices.keyboard == .computer else { return players }
        return players + [.separator(), Self.note(Self.pointerHelp)]
    }

    /// How strongly wheels pull and pads shake, in games that make them.
    private func motors(of player: PlayerControlling) -> [NSMenuItem] {
        strengths(String(localized: "Force Feedback"), player.forceFeedback) { [weak player] in player?.forceFeedback = $0 }
            + strengths(String(localized: "Vibration"), player.vibration) { [weak player] in player?.vibration = $0 }
    }

    private func strengths(
        _ title: String, _ current: ForceFeedback?, choose: @escaping @MainActor (ForceFeedback) -> Void
    ) -> [NSMenuItem] {
        guard let current else { return [] }
        return [.separator(), .sectionHeader(title: title)] + ForceFeedback.allCases.map { strength in
            let item = ActionItem(strength.title) { choose(strength) }
            item.state = strength == current ? .on : .off
            return item
        }
    }

    private func choices(for person: PlayerDevices.Player, in devices: PlayerDevices, player: PlayerControlling) -> [NSMenuItem] {
        let options = devices.options(for: person.number)
        var items: [NSMenuItem] = options.map { option in
            let item = ActionItem(Self.name(of: option, in: devices)) { [weak player] in player?.assign(option, to: person.number) }
            item.state = option == person.choice ? .on : .off
            return item
        }
        let next = options.firstIndex(of: person.choice).map { options[($0 + 1) % options.count] } ?? nil
        items += [
            .separator(),
            ActionItem(
                String(localized: "Next Device"), key: person.number < 10 ? String(person.number) : "",
                modifiers: [.command, .option, .control]
            ) { [weak player] in player?.assign(next, to: person.number) },
        ]
        if person.usesMouse, devices.offersMice { items += [.separator()] + mice(for: person, in: devices, player: player) }
        if let keys = person.specialKeys {
            items += [.separator()] + help(for: keys, looksWithMouse: person.choice?.mouseStick != nil)
        }
        return items
    }

    /// Whose mouse is whose.
    private func mice(for person: PlayerDevices.Player, in devices: PlayerDevices, player: PlayerControlling) -> [NSMenuItem] {
        let choices: [(name: String, id: MouseID?)] = [(String(localized: "Automatic"), nil)] + devices.mice.map { ($0.name, $0.id) }
        return [Self.note(String(localized: "Mouse"))] + choices.map { choice in
            let item = ActionItem(choice.name) { [weak player] in player?.assign(mouse: choice.id, to: person.number) }
            item.state = choice.id == person.mouseChoice ? .on : .off
            return item
        }
    }

    /// Which keys do what, as nobody could guess.
    private func help(for keys: [Int: Set<Int>], looksWithMouse: Bool) -> [NSMenuItem] {
        func names(_ controls: [Int]) -> String {
            controls.compactMap { keys[$0]?.min() }.map(name).joined(separator: "  ")
        }
        let lines = [
            String(localized: "Move: \(names([4, 6, 5, 7]))"),
            String(localized: "Buttons: \(names([0, 8, 1, 9, 10, 11, 12, 13]))"),
            String(localized: "Select and Start: \(names([2, 3]))"),
        ] + (looksWithMouse ? [Self.pointerHelp] : [])
        return lines.map(Self.note)
    }

    private static func note(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func name(of source: Int) -> String {
        if case .button(let button)? = MouseSource(number: source) { return MouseInput.button(button).labelBesideKeys }
        return keyNames.name(of: KeyInput(code: source))
    }

    static func current(of person: PlayerDevices.Player, in devices: PlayerDevices) -> String {
        let names = [
            person.gamepad.map { name(of: .gamepad($0), in: devices) },
            person.keyboard.map { name(of: person.choice?.ownKeyboard == $0 ? person.choice : .oneKeyboard($0), in: devices) },
            person.usesKeyboard
                ? name(of: person.choice.flatMap { $0.usesKeyboard ? $0 : nil } ?? .keyboard, in: devices) : nil,
            person.mouse.flatMap { id in devices.mice.first { $0.id == id }?.name },
        ].compactMap { $0 }
        if !names.isEmpty { return names.joined(separator: " + ") }
        if person.choice?.isPersonal == true { return String(localized: "Not Connected") }
        return name(of: InputDevice.none, in: devices)
    }

    private static func keyboardName(_ id: KeyboardID, in devices: PlayerDevices) -> String? {
        devices.keyboards.first { $0.id == id }?.name.title
    }

    static func name(of device: InputDevice?, in devices: PlayerDevices) -> String {
        switch device {
        case nil: return String(localized: "Automatic")
        case .keyboard?:
            return devices.computerKeyboard?.title ?? String(localized: "Keyboard")
        case .oneKeyboard(let id)?:
            return keyboardName(id, in: devices) ?? String(localized: "Not Connected")
        case .oneKeyboardAndMouse(let id, let stick)?:
            guard let name = keyboardName(id, in: devices) else { return String(localized: "Not Connected") }
            switch stick {
            case .right: return String(localized: "\(name) and Mouse (Right Stick)")
            case .left: return String(localized: "\(name) and Mouse (Left Stick)")
            }
        case .keyboardAndMouse(.right)?: return String(localized: "Keyboard and Mouse (Right Stick)")
        case .keyboardAndMouse(.left)?: return String(localized: "Keyboard and Mouse (Left Stick)")
        case .some(.none): return String(localized: "None")
        case .gamepad(let id)?:
            guard let index = devices.gamepads.firstIndex(where: { $0.id == id }) else { return String(localized: "Not Connected") }
            let name = devices.gamepads[index].name
            let same = devices.gamepads.indices.filter { devices.gamepads[$0].name == name }
            guard same.count > 1, let place = same.firstIndex(of: index) else { return name }
            return "\(name) \(place + 1)"
        }
    }
}

extension ForceFeedback {
    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .gentle: String(localized: "Gentle")
        case .medium: String(localized: "Medium")
        case .strong: String(localized: "Strong")
        }
    }
}
