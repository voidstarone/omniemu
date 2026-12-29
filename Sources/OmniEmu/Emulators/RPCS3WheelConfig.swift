import Foundation

/// Plugs RPCS3's emulated Logitech G27 in for one launch and hands it a
/// player's pad.
///
/// RPCS3 keeps the wheel in one global file, LogitechG27.yml, with no way to
/// name another for a launch. The user's file is therefore set aside first
/// and put back when the game ends, or on the next launch if OmniEmu was not
/// running by then.
///
/// The wheel knows devices by type (`emulated_g27_device_type_id`) and
/// numbered joystick inputs, even for gamepads. Two pads of one model are
/// the same device to it, so either would steer.
struct RPCS3WheelConfigWriter {
    private let fileURL: URL
    private let fileSystem: FileSystem
    private let reader: EmulatorConfigFileReader

    init(dataDirectory: RPCS3DataDirectory, fileSystem: FileSystem) {
        fileURL = dataDirectory.root.appendingPathComponent("LogitechG27.yml")
        self.fileSystem = fileSystem
        reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    /// Where the user's file waits. Empty when there was none.
    var backupURL: URL { fileURL.appendingPathExtension("omniemu-backup") }

    /// Sets the wheel up when a player has it and returns the players as
    /// their usual pad ports should see them. The first with a wheel gets
    /// it, as RPCS3 has only one, and their pad stays connected but quiet,
    /// or every pedal would also press a DualShock button. Players whose
    /// wheel cannot be had are left to the emulator's own settings.
    func prepareForLaunch(players: [PlayerPad]) -> [PlayerPad] {
        let isWheel = { (player: PlayerPad) in player.controllerKey == ConsoleControllerCatalog.logitechG27Key }
        let driver = players.first(where: isWheel)
        let isReady = driver.map(plugIn) ?? false
        if !isReady { restore() }
        return players.compactMap { player in
            guard isWheel(player) else { return player }
            guard isReady, player.player == driver?.player else { return nil }
            // A real wheel leaves the player's usual port alone.
            return player.pad.isGamepad ? player.silenced : nil
        }
    }

    private func plugIn(for driver: PlayerPad) -> Bool {
        guard let users = userFile(), let text = Self.contents(for: driver, base: users) else { return false }
        do {
            if !fileSystem.fileExists(atPath: backupURL.path) {
                try fileSystem.writeData(Data(users.utf8), to: backupURL, options: .atomic)
            }
            try fileSystem.writeData(Data(text.utf8), to: fileURL, options: .atomic)
            return true
        } catch {
            NSLog("OmniEmu RPCS3: failed to set up the wheel: %@", error.localizedDescription)
            return false
        }
    }

    /// Puts the user's file back. Does nothing when it is in place.
    func restore() {
        guard fileSystem.fileExists(atPath: backupURL.path) else { return }
        guard let users = reader.read(backupURL).text else {
            NSLog("OmniEmu RPCS3: cannot read %@; leaving the wheel set up", backupURL.path)
            return
        }
        do {
            if users.isEmpty {
                if fileSystem.fileExists(atPath: fileURL.path) { try fileSystem.removeItem(at: fileURL) }
            } else {
                try fileSystem.writeData(Data(users.utf8), to: fileURL, options: .atomic)
            }
            try fileSystem.removeItem(at: backupURL)
        } catch {
            NSLog("OmniEmu RPCS3: failed to restore the wheel settings: %@", error.localizedDescription)
        }
    }

    /// Nil when it exists but cannot be read, and so could not be put back.
    private func userFile() -> String? {
        let url = fileSystem.fileExists(atPath: backupURL.path) ? backupURL : fileURL
        switch reader.read(url) {
        case .text(let text): return text
        case .missing: return ""
        case .unreadable, .notUTF8:
            NSLog("OmniEmu RPCS3: cannot read %@; wheel not set up", url.path)
            return nil
        }
    }

    // MARK: - File contents

    /// `base` with the pad on every input of the wheel and the wheel
    /// plugged in; nil (logged) when the pad cannot steer it.
    static func contents(for player: PlayerPad, base: String) -> String? {
        // Only a gamepad's own controls need the mapping.
        guard let shape = player.pad.joystick, shape.mapping != nil || !player.pad.isGamepad else {
            NSLog("OmniEmu RPCS3: %@ has no joystick numbers; wheel not set up", player.pad.name)
            return nil
        }
        let mapping = SDLGamepadMapping(shape.mapping ?? "")
        guard let steering = steering(for: player, mapping: mapping) else {
            NSLog("OmniEmu RPCS3: the wheel needs both ways of one stick to steer; wheel not set up")
            return nil
        }
        let device = deviceTypeID(player.pad, shape)
        let pedals = pedalNames.map { input, key in
            (key, player.inputs(for: input).lazy.compactMap { pedal(for: $0, mapping: mapping) }.first, Entry.releasedPedal)
        }
        let buttons = buttonNames.map { input, key in
            (key, player.inputs(for: input).lazy.compactMap { button(for: $0, mapping: mapping) }.first, Entry.releasedButton)
        }
        let entries = [("steering", Optional(steering), Entry.releasedButton)] + pedals + buttons
        let mapped = entries.sorted { $0.0 < $1.0 }.reduce(base) { text, entry in
            YAMLSectionEditor.replacingSection(
                entry.0, body: (entry.1 ?? entry.2).lines(device: entry.1 == nil ? 0 : device), in: text
            )
        }
        return YAMLSectionEditor.settingTopLevel("enabled", to: "true", in: mapped)
    }

    /// `num_buttons:10 << 52 | num_hats:10 << 42 | num_axes:10 << 32 |
    /// vendor_id:16 << 16 | product_id:16`
    static func deviceTypeID(_ pad: ConnectedPad, _ shape: JoystickShape) -> UInt64 {
        func field(_ value: Int, _ bits: Int, _ shift: Int) -> UInt64 { (UInt64(max(value, 0)) & (1 << bits - 1)) << shift }
        return field(pad.productID, 16, 0) | field(pad.vendorID, 16, 16) | field(shape.axisCount, 10, 32)
            | field(shape.hatCount, 10, 42) | field(shape.buttonCount, 10, 52)
    }

    /// One mapping of the wheel's.
    struct Entry: Equatable {
        var type: String
        var id: Int
        var hat = ""
        var isReversed = false

        static let releasedButton = Entry(type: "button", id: 0)
        /// Without a device a pedal reads as the lowest value, which is
        /// pressed, unless reversed.
        static let releasedPedal = Entry(type: "axis", id: 0, isReversed: true)

        func lines(device: UInt64) -> [String] {
            [
                "  device_type_id: \(device)", "  type: \(type)", "  id: \(id)",
                "  hat: \(hat.isEmpty ? "\"\"" : hat)", "  reverse: \(isReversed)",
            ]
        }
    }

    /// RPCS3 takes steering as one whole axis with right at the high end.
    static func steering(for player: PlayerPad, mapping: SDLGamepadMapping) -> Entry? {
        let turn = TwoWayBinding(
            decrease: player.inputs(for: "steering.left"), increase: player.inputs(for: "steering.right")
        )
        return turn.axes.lazy.compactMap { axis -> Entry? in
            switch axis.axis {
            case .joystick(let id):
                return Entry(type: "axis", id: id, isReversed: axis.isReversed)
            case .pad(let pad):
                guard case .axis(let id, let isReversed) = mapping.input(for: pad) else { return nil }
                return Entry(type: "axis", id: id, isReversed: isReversed != axis.isReversed)
            case .mouse:
                return nil
            }
        }.first
    }

    /// Pedals rest at the high end, a trigger's joystick axis at the low
    /// one. Anything that rests in the middle, buttons included, would
    /// leave the pedal half pressed.
    static func pedal(for input: PadInput, mapping: SDLGamepadMapping) -> Entry? {
        switch input {
        case .control(let control): return pedal(for: control, mapping: mapping)
        case .joystick(.axis(let id, let span)) where span.isWhole: return wholeAxis(id, span)
        case .joystick, .mouse, .key: return nil
        }
    }

    /// A real pedal; most rest at the high end as the wheel's own do.
    private static func wholeAxis(_ id: Int, _ span: JoystickInput.AxisSpan) -> Entry {
        Entry(type: "axis", id: id, isReversed: span == .full)
    }

    private static func pedal(for control: PadControl, mapping: SDLGamepadMapping) -> Entry? {
        guard let axis = control.analog?.axis, axis.isTrigger,
              case .axis(let id, let isReversed) = mapping.input(for: axis) else { return nil }
        return Entry(type: "axis", id: id, isReversed: !isReversed)
    }

    /// An axis counts as pressed while in the lowest quarter; reversed,
    /// while it is not. Right and down on a stick cannot be told that way.
    static func button(for input: PadInput, mapping: SDLGamepadMapping) -> Entry? {
        switch input {
        case .control(let control): return button(for: control, mapping: mapping)
        case .joystick(.button(let id)): return Entry(type: "button", id: id)
        case .joystick(.hat(let id, let direction)): return Entry(type: "hat", id: id, hat: direction.rawValue)
        case .joystick(.axis(let id, .negativeHalf)): return Entry(type: "axis", id: id)
        case .joystick(.axis(_, .positiveHalf)): return nil
        case .joystick(.axis(let id, let span)): return wholeAxis(id, span)
        case .mouse, .key: return nil
        }
    }

    private static func button(for control: PadControl, mapping: SDLGamepadMapping) -> Entry? {
        if let (axis, half) = control.analog {
            guard case .axis(let id, let isReversed) = mapping.input(for: axis) else { return nil }
            if axis.isTrigger { return Entry(type: "axis", id: id, isReversed: !isReversed) }
            return (half == .negative) != isReversed ? Entry(type: "axis", id: id) : nil
        }
        switch mapping.input(for: control) {
        case .button(let id): return Entry(type: "button", id: id)
        case .hat(let id, let direction): return Entry(type: "hat", id: id, hat: direction.rawValue)
        case .axis, nil: return nil
        }
    }

    // MARK: - Names (LogitechG27Config.h)

    static let pedalNames = ["pedal_gas": "throttle", "pedal_brake": "brake", "pedal_clutch": "clutch"]

    static let buttonNames: [String: String] = [
        "shoulder_right": "shift_up", "shoulder_left": "shift_down",
        "dpad_up": "up", "dpad_down": "down", "dpad_left": "left", "dpad_right": "right",
        "button_cross": "cross", "button_circle": "circle", "button_square": "square", "button_triangle": "triangle",
        "trigger_left": "l2", "trigger_right": "r2", "button_l3": "l3", "button_r3": "r3",
        "button_plus": "plus", "button_minus": "minus",
        "dial.right": "dial_clockwise", "dial.left": "dial_anticlockwise", "button_dial": "dial_center",
        "button_select": "select", "button_start": "pause",
        "gear_1": "shifter_1", "gear_2": "shifter_2", "gear_3": "shifter_3",
        "gear_4": "shifter_4", "gear_5": "shifter_5", "gear_6": "shifter_6", "gear_r": "shifter_r",
    ]
}
