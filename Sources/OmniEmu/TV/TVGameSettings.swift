import PlayerControl

/// Something the TV's menu over a game can change.
struct TVGameSetting {
    struct Choice {
        let token: String
        let title: String
        let choose: @MainActor () -> Void
    }

    let id: String
    let title: String
    /// What it is now, in words.
    let value: String
    let choices: [Choice]
    /// Nil when it is none of them, such as a pad that is gone.
    let chosen: String?
}

/// Makes the settings of one kind for a game.
@MainActor
protocol TVGameSettingMaking {
    /// Empty where the game has none.
    func settings(of player: PlayerControlling) -> [TVGameSetting]
}

/// How the picture is drawn, such as on an old television.
struct TVPictureSetting: TVGameSettingMaking {
    func settings(of player: PlayerControlling) -> [TVGameSetting] {
        guard !player.filters.isEmpty else { return [] }
        return [TVGameSetting(
            id: "picture", title: String(localized: "Picture"), value: player.filter.title,
            choices: player.filters.map { filter in
                .init(token: filter.rawValue, title: filter.title) { player.filter = filter }
            },
            chosen: player.filter.rawValue
        )]
    }
}

/// Which of a console's screens the TV shows, and whether the Mac shows the
/// touch screen meanwhile.
struct TVScreensSetting: TVGameSettingMaking {
    func settings(of player: PlayerControlling) -> [TVGameSetting] {
        guard let choice = player.screens else { return [] }
        return [TVGameSetting(
            id: "screens", title: String(localized: "Screens"), value: choice.screens.title,
            choices: choice.offered.map { screens in
                .init(token: screens.rawValue, title: screens.title) { player.screens?.screens = screens }
            },
            chosen: choice.screens.rawValue
        )]
    }
}

/// Who plays with which pad. Nobody at the TV has the Mac's keyboard.
struct TVControllerSettings: TVGameSettingMaking {
    func settings(of player: PlayerControlling) -> [TVGameSetting] {
        let devices = player.devices
        return devices.players
            .filter { $0.number <= max(devices.gamepads.count, 1) || $0.choice != nil || $0.gamepad != nil }
            .map { setting(for: $0, in: devices, player: player) }
    }

    private func setting(for person: PlayerDevices.Player, in devices: PlayerDevices, player: PlayerControlling) -> TVGameSetting {
        TVGameSetting(
            id: "player\(person.number)", title: String(localized: "Player \(person.number)"), value: value(of: person, in: devices),
            choices: devices.options(for: person.number).compactMap { option in
                Self.token(of: option).map { token in
                    .init(token: token, title: ControlsMenu.name(of: option, in: devices)) { player.assign(option, to: person.number) }
                }
            },
            chosen: Self.token(of: person.choice)
        )
    }

    private func value(of person: PlayerDevices.Player, in devices: PlayerDevices) -> String {
        guard person.choice == nil, let pad = person.gamepad else { return ControlsMenu.name(of: person.choice, in: devices) }
        return String(localized: "Automatic (\(ControlsMenu.name(of: .gamepad(pad), in: devices)))")
    }

    /// Nil for what is of no use at the TV.
    private static func token(of device: InputDevice?) -> String? {
        switch device {
        case nil: "automatic"
        case .some(.none): "none"
        case .gamepad(let id)?: "\(id.kind)-\(id.number)" + (id.place.map { "-" + $0.rawValue } ?? "")
        case .keyboard?, .keyboardAndMouse?, .oneKeyboard?, .oneKeyboardAndMouse?: nil
        }
    }
}

/// How strongly wheels pull and pads shake for them.
struct TVForceFeedbackSetting: TVGameSettingMaking {
    func settings(of player: PlayerControlling) -> [TVGameSetting] {
        player.forceFeedback.map {
            [.strength(id: "forceFeedback", title: String(localized: "Force Feedback"), $0) { player.forceFeedback = $0 }]
        } ?? []
    }
}

/// How strongly pads shake in console games.
struct TVVibrationSetting: TVGameSettingMaking {
    func settings(of player: PlayerControlling) -> [TVGameSetting] {
        player.vibration.map {
            [.strength(id: "vibration", title: String(localized: "Vibration"), $0) { player.vibration = $0 }]
        } ?? []
    }
}

private extension TVGameSetting {
    static func strength(
        id: String, title: String, _ current: ForceFeedback, choose: @escaping @MainActor (ForceFeedback) -> Void
    ) -> TVGameSetting {
        TVGameSetting(
            id: id, title: title, value: current.title,
            choices: ForceFeedback.allCases.map { strength in .init(token: strength.rawValue, title: strength.title) { choose(strength) } },
            chosen: current.rawValue
        )
    }
}

/// How the Mac's power goes to speed or looks. The TV says itself what waits
/// for the next start, as the Mac's menu does.
struct TVPerformanceSetting: TVGameSettingMaking {
    func settings(of player: PlayerControlling) -> [TVGameSetting] {
        guard let current = player.performance, current.presets.count > 1 else { return [] }
        let title = [String(localized: "Performance"), current.effect.note].compactMap { $0 }.joined(separator: " – ")
        return [TVGameSetting(
            id: "performance", title: title, value: current.preset.title,
            choices: current.presets.map { preset in
                .init(token: preset.rawValue, title: preset.title) { player.performance?.preset = preset }
            },
            chosen: current.preset.rawValue
        )]
    }
}
