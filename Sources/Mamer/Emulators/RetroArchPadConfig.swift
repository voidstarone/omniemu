import Foundation

/// Hands the players' pads to RetroArch for one launch, through a settings
/// file added with `--appendconfig` and a remap folder of Mamer's own.
///
/// Layouts are remaps rather than button binds: RetroArch's macOS pad
/// driver answers a core that asks for all buttons at once in its own
/// fixed order, whatever they are bound to (mfi_joypad.m).
@MainActor
struct RetroArchPadConfig {
    private let settingsFile: URL
    private let launchDirectory: URL
    private let fileSystem: FileSystem
    private let systemPads: SystemPads
    private let reader: EmulatorConfigFileReader

    init(
        settingsFile: URL,
        launchDirectory: URL,
        fileSystem: FileSystem = DefaultFileSystem(),
        systemPads: SystemPads = SystemPadsImpl()
    ) {
        self.settingsFile = settingsFile
        self.launchDirectory = launchDirectory
        self.fileSystem = fileSystem
        self.systemPads = systemPads
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    private static let managedMarker = "# Managed by Mamer (pad layouts). Rewritten on every launch that uses them."

    private var remapDirectory: URL { launchDirectory.appendingPathComponent("remaps", isDirectory: true) }
    private var optionsFile: URL { launchDirectory.appendingPathComponent("core-options.cfg") }
    private var launchSettingsFile: URL { launchDirectory.appendingPathComponent("launch.cfg") }

    /// The settings RetroArch starts from: its own file, or the one named
    /// in the user's extra arguments.
    static func settingsFile(arguments: [String]) -> URL {
        for option in ["--config", "-c"] {
            if let path = value(of: option, in: arguments) { return URL(fileURLWithPath: expanded(path)) }
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Application Support/RetroArch/config/retroarch.cfg")
    }

    /// Writes the files for this launch and returns `arguments` with them
    /// added; unchanged when no player has a pad, the core's controls are
    /// not known or something cannot be written, so the game starts with
    /// the user's own setup.
    func installForLaunch(
        of game: GameDefinition, players everyone: [PlayerPad], arguments: [String], multitap: MultitapState = .usersOwn
    ) -> [String] {
        restoreSettings()
        guard !everyone.isEmpty else { return arguments }
        let corePath = game.launchHints["core"] ?? ""
        guard let core = LibretroCorePads.core(atPath: corePath), let map = core.consoles[game.consoleKey] else {
            NSLog("Mamer RetroArch: controls of core \"%@\" for %@ are not known; pads keep RetroArch's layout",
                  corePath, game.consoleKey)
            return arguments
        }
        let players = everyone.filter { map.readsMouse || !$0.pad.reference.isMouse }
        if players.count < everyone.count {
            NSLog("Mamer RetroArch: core \"%@\" does not follow the mouse", core.fileName)
            guard !players.isEmpty else { return arguments }
        }
        let settings = RetroArchConfigText(reader.read(settingsFile).text ?? "")
        let userFiles = UserFiles(settings: settings, settingsFile: settingsFile, core: core, game: game)
        let layouts = players.map { RetroArchPlayerRemap(player: $0, map: map, among: players) }

        let plugged = multitap == .plugged ? map.multitap : nil
        if multitap == .plugged, plugged == nil {
            NSLog("Mamer RetroArch: no multitap known for core \"%@\"", core.fileName)
        }

        var launch = launchSettings(for: layouts)
        var files = [(
            remapDirectory.appendingPathComponent("\(core.libraryName)/\(core.libraryName).rmp"),
            Self.remap(layouts, multitap: plugged, over: firstText(of: userFiles.remaps))
        )]
        if let options = Self.options(
            map.options(with: plugged), players: players, over: RetroArchConfigText(firstText(of: userFiles.options))
        ) {
            files.append((optionsFile, options))
            launch["game_specific_options"] = "false"
            launch["global_core_options"] = "true"
            launch["core_options_path"] = optionsFile.path
        }
        files.append((launchSettingsFile, launch))
        do {
            try saveOriginals(of: launch.keys, in: settings)
            for (url, contents) in files {
                try write(Self.managedMarker + "\n" + contents.text, to: url)
            }
        } catch {
            NSLog("Mamer RetroArch: failed to write pad layouts: %@", error.localizedDescription)
            return arguments
        }
        return Self.appending(launchSettingsFile.path, to: arguments)
    }

    private func write(_ text: String, to url: URL) throws {
        try fileSystem.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileSystem.writeData(Data(text.utf8), to: url, options: .atomic)
    }

    private func firstText(of files: [URL]) -> String {
        files.lazy.compactMap { reader.read($0).text }.first ?? ""
    }

    // MARK: - Settings

    private func launchSettings(for layouts: [RetroArchPlayerRemap]) -> RetroArchConfigText {
        var launch = RetroArchConfigText()
        // The pad driver whose numbers are used below, RetroArch's own
        // choice on macOS.
        launch["input_joypad_driver"] = "mfi"
        launch["input_autodetect_enable"] = "true"
        launch["input_remap_binds_enable"] = "true"
        launch["auto_remaps_enable"] = "true"
        launch["input_remap_sort_by_controller_enable"] = "false"
        launch["input_remapping_directory"] = remapDirectory.path
        // Or RetroArch would keep all of this.
        launch["config_save_on_exit"] = "false"
        // Reservations are worked out from the plain order.
        for player in 1...Self.maxUsers { launch["input_player\(player)_joypad_index"] = "\(player - 1)" }
        for (key, value) in layouts.flatMap(\.settings) { launch[key] = value }
        // Or the pointer would stop at the edge of the screen.
        if layouts.contains(where: \.player.pad.reference.isMouse) { launch["input_auto_mouse_grab"] = "true" }

        // RetroArch numbers pads as they connect, which differs from
        // launch to launch; a reserved name brings a pad to its player.
        let pads = systemPads.connected
        for layout in layouts where !layout.player.pad.reference.isMouse {
            let name = pads.uniqueName(of: layout.player.pad)
            let prefix = "input_player\(layout.player.player)_"
            launch[prefix + "device_reservation_type"] = name == nil ? "0" : "2"
            launch[prefix + "reserved_device"] = name ?? ""
            if name == nil {
                NSLog("Mamer RetroArch: player %d's %@ cannot be told from the other pads; RetroArch's order decides",
                      layout.player.player, layout.player.pad.name)
            }
        }
        return launch
    }

    private static let maxUsers = 16

    // MARK: - Remaps

    /// The user's remaps with the players' lines replaced.
    static func remap(
        _ layouts: [RetroArchPlayerRemap], multitap: LibretroPadMap.Multitap? = nil, over user: String
    ) -> RetroArchConfigText {
        var remap = RetroArchConfigText(user)
        for layout in layouts {
            let player = layout.player.player
            let deviceKey = "input_libretro_device_p\(player)"
            let userDevice = remap[deviceKey].flatMap { Int($0) }
            // The mouse goes past the remaps; a pad may still use them.
            if !layout.player.pad.reference.isMouse {
                remap.remove { key in
                    ["btn_", "stk_", "analog_dpad_mode"].contains { key.hasPrefix("input_player\(player)_\($0)") }
                }
            }
            for (key, value) in layout.remaps { remap[key] = value }
            remap["input_remap_port_p\(player)"] = "\(player - 1)"
            remap[deviceKey] = "\(layout.device ?? userDevice.flatMap(gamepadDevice) ?? RetroArchPlayerRemap.gamepad)"
        }
        // All pads on a multitap are of one kind: that of its first player.
        if let multitap, let first = layouts.first(where: { $0.player.player == multitap.port }) ?? layouts.first,
           let device = multitap.devices[first.player.controllerKey] {
            remap["input_libretro_device_p\(multitap.port)"] = "\(device)"
        }
        return remap
    }

    /// A device the user chose for the core, if it is a kind of gamepad.
    private static func gamepadDevice(_ device: Int) -> Int? {
        device & 0xFF == RetroArchPlayerRemap.gamepad ? device : nil
    }

    // MARK: - Core options

    /// The user's core options with the layout's own set; nil when they
    /// already are as needed.
    static func options(
        _ options: [LibretroPadMap.Option], players: [PlayerPad], over user: RetroArchConfigText
    ) -> RetroArchConfigText? {
        var result = user
        let needed = options.filter { option in
            players.contains { player in
                (option.player ?? player.player) == player.player
                    && option.controllerKeys?.contains(player.controllerKey) != false
                    && option.input.map { !player.controls(for: $0).isEmpty } != false
            }
        }
        let changed = needed.filter { (user[$0.key] ?? $0.defaultValue) != $0.value }
        guard !changed.isEmpty else { return nil }
        for option in changed { result[option.key] = option.value }
        return result
    }

    /// Where RetroArch would look for the user's remaps and core options,
    /// first match first: the game's, the content folder's, the core's.
    private struct UserFiles {
        let remaps: [URL]
        let options: [URL]

        init(settings: RetroArchConfigText, settingsFile: URL, core: LibretroCorePads, game: GameDefinition) {
            let configDirectory = settingsFile.deletingLastPathComponent()
            func path(_ key: String) -> URL? {
                settings[key].flatMap { $0.isEmpty || $0 == "default" ? nil : URL(fileURLWithPath: expanded($0)) }
            }
            func files(in directory: URL, _ names: [String], _ fileExtension: String) -> [URL] {
                names.map { directory.appendingPathComponent("\(core.libraryName)/\($0).\(fileExtension)") }
            }
            let media = game.mediaURL
            let gameNames = [
                media.deletingPathExtension().lastPathComponent, media.deletingLastPathComponent().lastPathComponent,
            ]
            remaps = files(
                in: path("input_remapping_directory") ?? configDirectory.appendingPathComponent("remaps"),
                gameNames + [core.libraryName], "rmp"
            )
            let optionsDirectory = path("rgui_config_directory") ?? configDirectory
            options = files(in: optionsDirectory, settings["game_specific_options"] == "false" ? [] : gameNames, "opt")
                + files(in: optionsDirectory, settings["global_core_options"] == "true" ? [] : [core.libraryName], "opt")
                + [path("core_options_path") ?? configDirectory.appendingPathComponent("retroarch-core-options.cfg")]
        }
    }

    // MARK: - The user's settings

    /// "Save Current Configuration" in RetroArch's menu writes the launch's
    /// settings into the user's own; this puts the originals back.
    func restoreSettings() {
        guard case .text(var text) = reader.read(settingsFile),
              let directory = RetroArchConfigText(text)["input_remapping_directory"],
              Self.expanded(directory) == remapDirectory.path,
              let originals = originals.load() else { return }
        for original in originals { text = original.applied(to: text) }
        do {
            try fileSystem.writeData(Data(text.utf8), to: settingsFile, options: .atomic)
        } catch {
            NSLog("Mamer RetroArch: failed to restore settings: %@", error.localizedDescription)
        }
    }

    private var originals: JSONFileStore<[EmulatorSetting]> {
        JSONFileStore(
            fileURL: launchDirectory.appendingPathComponent("original-settings.json"),
            fs: fileSystem, label: "RetroArchPadConfig"
        )
    }

    private struct OriginalsNotSaved: Error {}

    private func saveOriginals(of keys: [String], in settings: RetroArchConfigText) throws {
        let values = keys.map { key in EmulatorSetting(key: key, value: settings[key].map { "\"\($0)\"" }) }
        originals.save(values)
        guard originals.load() == values else { throw OriginalsNotSaved() }
    }

    // MARK: - Arguments

    /// RetroArch reads only the last `--appendconfig`, which can name
    /// several files; later ones win.
    static func appending(_ path: String, to arguments: [String]) -> [String] {
        let option = "--appendconfig"
        let files = [value(of: option, in: arguments), path].compactMap { $0 }.joined(separator: "|")
        return ["\(option)=\(files)"] + removing(option, from: arguments)
    }

    /// The last value of an option written as "--option=value" or as two
    /// arguments.
    private static func value(of option: String, in arguments: [String]) -> String? {
        arguments.indices.reversed().lazy.compactMap { index in
            if arguments[index].hasPrefix(option + "=") { return String(arguments[index].dropFirst(option.count + 1)) }
            return arguments[index] == option && index + 1 < arguments.count ? arguments[index + 1] : nil
        }.first
    }

    private static func removing(_ option: String, from arguments: [String]) -> [String] {
        var kept: [String] = []
        var skipsValue = false
        for argument in arguments {
            if skipsValue {
                skipsValue = false
            } else if argument == option {
                skipsValue = true
            } else if !argument.hasPrefix(option + "=") {
                kept.append(argument)
            }
        }
        return kept
    }

    private nonisolated static func expanded(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}

/// One player's lines in RetroArch's files.
struct RetroArchPlayerRemap {
    /// `RETRO_DEVICE_JOYPAD`; the higher bits of a device number say which
    /// kind of gamepad.
    static let gamepad = 1

    let player: PlayerPad
    /// The libretro device the controller needs, if any in particular.
    let device: Int?
    /// Remap file lines: what each control of the pad does.
    let remaps: [(key: String, value: String)]
    /// Settings lines: which button of the pad each control is.
    let settings: [(key: String, value: String)]

    init(player: PlayerPad, map: LibretroPadMap, among players: [PlayerPad] = []) {
        self.player = player
        device = map.device(for: player, among: players)
        guard !player.pad.reference.isMouse else {
            remaps = []
            settings = []
            return
        }

        // A control does one thing in RetroArch: the first input wins.
        var targets: [RetroPad: RetroPad] = [:]
        for input in ConsoleInputCatalog.inputs(forConsoleKey: player.controllerKey) {
            guard let target = map.targets[input.id] else { continue }
            for control in player.controls(for: input.id) {
                targets[RetroPad(control)] = targets[RetroPad(control)] ?? target
            }
        }

        // RetroArch drops a stick axis that is remapped in one direction
        // only (input_state_internal). Crossing over the two directions
        // makes both of them remaps.
        var physical = Dictionary(uniqueKeysWithValues: Self.sticks.map { ($0.pad, $0.axis) })
        for index in stride(from: 0, to: Self.sticks.count, by: 2) {
            let plus = Self.sticks[index].pad, minus = Self.sticks[index + 1].pad
            guard (targets[plus] == plus) != (targets[minus] == minus) else { continue }
            swapAt(&targets, plus, minus)
            swapAt(&physical, plus, minus)
        }

        let prefix = "input_player\(player.player)_"
        var remaps: [(key: String, value: String)] = []
        var settings = [(key: prefix + "analog_dpad_mode", value: "0")]
        for (id, name) in Self.buttonNames.enumerated() {
            remaps.append((prefix + "btn_" + name, Self.value(targets[RetroPad(rawValue: id)!])))
            settings.append((prefix + name + "_btn", "\(id)"))
            settings.append((prefix + name + "_axis", Self.triggerAxes[name] ?? "nul"))
        }
        for stick in Self.sticks {
            remaps.append((prefix + "stk_" + stick.remapName, Self.value(targets[stick.pad])))
            settings.append((prefix + stick.bindName + "_btn", "nul"))
            settings.append((prefix + stick.bindName + "_axis", physical[stick.pad]!))
        }
        self.remaps = remaps
        self.settings = settings
    }

    private static func value(_ target: RetroPad?) -> String {
        "\(target?.rawValue ?? -1)"
    }

    /// In the order of their numbers, which are also the driver's.
    private static let buttonNames = [
        "b", "y", "select", "start", "up", "down", "left", "right", "a", "x", "l", "r", "l2", "r2", "l3", "r3",
    ]
    private static let triggerAxes = ["l2": "+4", "r2": "+5"]

    /// Stick directions in pairs. `axis` is the mfi driver's, which counts
    /// up as positive.
    private static let sticks: [(pad: RetroPad, remapName: String, bindName: String, axis: String)] = [
        (.leftStickRight, "l_x+", "l_x_plus", "+0"), (.leftStickLeft, "l_x-", "l_x_minus", "-0"),
        (.leftStickDown, "l_y+", "l_y_plus", "-1"), (.leftStickUp, "l_y-", "l_y_minus", "+1"),
        (.rightStickRight, "r_x+", "r_x_plus", "+2"), (.rightStickLeft, "r_x-", "r_x_minus", "-2"),
        (.rightStickDown, "r_y+", "r_y_plus", "-3"), (.rightStickUp, "r_y-", "r_y_minus", "+3"),
    ]
}

private func swapAt<Value>(_ table: inout [RetroPad: Value], _ one: RetroPad, _ other: RetroPad) {
    (table[one], table[other]) = (table[other], table[one])
}
