import Foundation

/// Reads the shortcut that opens an emulator's own in-game menu.
protocol EmulatorMenuShortcutReading {
    /// Whether the emulator has an in-game menu at all.
    func hasMenu(emulatorID: String) -> Bool
    /// The shortcut as the emulator's settings hold it right now. Read from
    /// disk on every call: the user can rebind it at any time.
    func currentShortcut(emulatorID: String) -> EmulatorKeyStroke?
}

struct EmulatorMenuShortcutReaderImpl: EmulatorMenuShortcutReading {
    /// Configured emulator executables by backend id.
    let executables: [String: URL]
    var support = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        .appendingPathComponent("Library/Application Support", isDirectory: true)
    var fileSystem: FileSystem = DefaultFileSystem()

    func hasMenu(emulatorID: String) -> Bool {
        EmulatorMenuShortcutSource.all[emulatorID] != nil
    }

    func currentShortcut(emulatorID: String) -> EmulatorKeyStroke? {
        guard let source = EmulatorMenuShortcutSource.all[emulatorID],
              let executable = executables[emulatorID] else { return nil }
        let reader = EmulatorConfigFileReader(fileSystem: fileSystem)
        let file = source.file(executable, support, reader)
        switch reader.read(file) {
        case .text(let text):
            return source.parse(text)
        case .missing:
            return source.builtIn
        case .unreadable, .notUTF8:
            NSLog("Mamer overlay: cannot read the menu shortcut in %@", file.path)
            return nil
        }
    }
}

/// Where one emulator keeps its menu shortcut, and how to read it.
private struct EmulatorMenuShortcutSource: Sendable {
    /// The settings file, given the emulator executable and the user's
    /// Application Support folder.
    let file: @Sendable (_ executable: URL, _ support: URL, _ files: EmulatorConfigFileReader) -> URL
    /// The shortcut in the file's text; nil when the user unbound it or
    /// bound something that cannot be typed.
    let parse: @Sendable (String) -> EmulatorKeyStroke?
    /// The emulator's own default, for when it has no settings file.
    let builtIn: EmulatorKeyStroke?

    /// DOSBox Staging and Dolphin are absent: they have no in-game menu.
    static let all: [String: EmulatorMenuShortcutSource] = [
        BackendID.duckStation: pauseMenu(settings: "DuckStation/settings.ini"),
        BackendID.pcsx2: pauseMenu(settings: "PCSX2/inis/PCSX2.ini"),
        BackendID.retroArch: retroArch,
        BackendID.rpcs3: rpcs3,
        BackendID.mame: mame,
    ]

    /// DuckStation and PCSX2 share a format: `OpenPauseMenu =
    /// Keyboard/Shift & Keyboard/F1`, one line per binding. Both write
    /// their defaults out, so a missing line means unbound.
    private static func pauseMenu(settings: String) -> EmulatorMenuShortcutSource {
        EmulatorMenuShortcutSource(
            file: { _, support, _ in support.appendingPathComponent(settings) },
            parse: { text in
                let lines = INISectionEditor.body(ofSection: "Hotkeys", in: text) ?? []
                return SettingsLines.values(of: "OpenPauseMenu", in: lines).lazy.compactMap(keyboardBinding).first
            },
            builtIn: EmulatorKeyStroke(keyNames: ["escape"])
        )
    }

    /// Nil for a controller or mouse binding, which cannot be typed.
    @Sendable
    private static func keyboardBinding(_ binding: String) -> EmulatorKeyStroke? {
        let prefix = "Keyboard/"
        let parts = binding.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.allSatisfy({ $0.hasPrefix(prefix) }) else { return nil }
        return EmulatorKeyStroke(
            keyNames: parts.flatMap { $0.dropFirst(prefix.count).components(separatedBy: "+") },
            modifierNames: ["shift": .shift, "alt": .option]
        )
    }

    /// `input_menu_toggle = "f1"`; "nul" is unbound.
    private static let retroArch: EmulatorMenuShortcutSource = {
        let builtIn = EmulatorKeyStroke(keyNames: ["f1"])
        return EmulatorMenuShortcutSource(
            file: { _, support, _ in support.appendingPathComponent("RetroArch/config/retroarch.cfg") },
            parse: { text in
                let lines = text.components(separatedBy: .newlines)
                guard let value = SettingsLines.values(of: "input_menu_toggle", in: lines).first else { return builtIn }
                return EmulatorKeyStroke(keyNames: [value])
            },
            builtIn: builtIn
        )
    }()

    /// Qt shortcut text (`gw_home_menu=Shift+F10`), written only once
    /// changed. Qt calls Command "Ctrl" and Control "Meta" on the Mac.
    private static let rpcs3: EmulatorMenuShortcutSource = {
        let builtIn = EmulatorKeyStroke(keyNames: ["shift", "f10"], modifierNames: ["shift": .shift])
        return EmulatorMenuShortcutSource(
            file: { _, support, _ in support.appendingPathComponent("rpcs3/GuiConfigs/CurrentSettings.ini") },
            parse: { text in
                let lines = INISectionEditor.body(ofSection: "Shortcuts", in: text) ?? []
                guard let value = SettingsLines.values(of: "gw_home_menu", in: lines).first else { return builtIn }
                return EmulatorKeyStroke(
                    keyNames: value.components(separatedBy: "+"),
                    modifierNames: ["shift": .shift, "ctrl": .command, "alt": .option, "meta": .control]
                )
            },
            builtIn: builtIn
        )
    }()

    /// `cfg/default.cfg` (XML), which lists only changed inputs.
    private static let mame: EmulatorMenuShortcutSource = {
        let builtIn = EmulatorKeyStroke(keyNames: ["tab"])
        return EmulatorMenuShortcutSource(
            file: { executable, _, files in
                MAMESettingsFolder.url("cfg_directory", default: "cfg", executable: executable, fs: files.fileSystem)
                    .appendingPathComponent("default.cfg")
            },
            parse: { text in
                guard let document = try? XMLDocument(xmlString: text) else { return nil }
                let nodes = try? document.nodes(forXPath: "//port[@type='UI_MENU']/newseq[@type='standard']")
                guard let sequence = nodes?.first?.stringValue else { return builtIn }
                return MAMEInputSequence.keyStroke(in: sequence)
            },
            builtIn: builtIn
        )
    }()
}

/// `key = value` lines, with optional quotes around the value.
private enum SettingsLines {
    static func values(of key: String, in lines: [String]) -> [String] {
        lines.compactMap { line in
            guard let equals = line.firstIndex(of: "="),
                  line[..<equals].trimmingCharacters(in: .whitespaces) == key else { return nil }
            return line[line.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\""))
        }
    }
}

/// MAME input sequences: `KEYCODE_LSHIFT KEYCODE_TAB OR JOYCODE_1_START`,
/// where `NOT` excludes the code after it.
private enum MAMEInputSequence {
    static func keyStroke(in sequence: String) -> EmulatorKeyStroke? {
        let tokens = sequence.split(whereSeparator: \.isWhitespace).map(String.init)
        return tokens.split(separator: "OR").lazy.compactMap { stroke(for: Array($0)) }.first
    }

    private static func stroke(for tokens: [String]) -> EmulatorKeyStroke? {
        let prefix = "KEYCODE_"
        var names: [String] = []
        var skipsNext = false
        for token in tokens {
            if skipsNext {
                skipsNext = false
            } else if token == "NOT" {
                skipsNext = true
            } else if token.hasPrefix(prefix) {
                names.append(String(token.dropFirst(prefix.count)))
            } else {
                return nil
            }
        }
        return EmulatorKeyStroke(keyNames: names, modifierNames: [
            "lshift": .shift, "rshift": .shift, "lcontrol": .control, "rcontrol": .control,
            "lalt": .option, "ralt": .option, "lwin": .command, "rwin": .command,
        ])
    }
}
