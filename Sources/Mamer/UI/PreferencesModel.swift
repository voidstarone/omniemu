import Foundation

/// Pure, AppKit-free helpers behind the Preferences UI. Keeping argument
/// parsing and config mutation here makes the window controller a thin view
/// layer and lets the behavior be unit tested without a running UI.
enum PreferencesModel {
    struct ValidationError: LocalizedError, Equatable {
        let message: String

        var errorDescription: String? { message }
    }

    /// Splits a space-separated argument string. Single and double quotes keep
    /// spaces inside one argument; a backslash escapes the next character.
    static func parseArguments(_ text: String) -> [String] {
        var arguments: [String] = []
        var current = ""
        var hasToken = false
        var quote: Character?
        var escaped = false

        for character in text {
            if escaped {
                current.append(character)
                hasToken = true
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
                hasToken = true
                continue
            }
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
                hasToken = true
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                hasToken = true
            } else if character.isWhitespace {
                if hasToken {
                    arguments.append(current)
                    current = ""
                    hasToken = false
                }
            } else {
                current.append(character)
                hasToken = true
            }
        }
        if hasToken {
            arguments.append(current)
        }
        return arguments
    }

    /// Formats arguments so `parseArguments` round-trips them exactly. Tokens
    /// containing whitespace, quotes or backslashes are double-quoted.
    static func formatArguments(_ arguments: [String]) -> String {
        arguments.map { argument in
            guard !argument.isEmpty else { return "\"\"" }
            let needsQuotes = argument.contains { character in
                character.isWhitespace || character == "\"" || character == "'" || character == "\\"
            }
            guard needsQuotes else { return argument }
            let escaped = argument
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        .joined(separator: " ")
    }

    static func expandPath(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    static func backendDisplayName(_ backendID: String) -> String {
        if let entry = EmulatorProviderFactory.knownBackends.first(where: { $0.id == backendID }) {
            return entry.displayName
        }
        return backendID.uppercased()
    }

    /// Expands "~" in every persisted path and trims empty group hints.
    static func normalizedEmulator(_ emulator: EmulatorConfig) -> EmulatorConfig {
        var copy = emulator
        copy.executable = expandPath(emulator.executable)
        copy.mediaDirectories = emulator.mediaDirectories.map { directory in
            MediaDirectoryConfig(path: expandPath(directory.path), group: normalizedGroup(directory.group))
        }
        copy.artworkDirectories = emulator.artworkDirectories.map { expandPath($0) }
        return copy
    }

    /// nil means the feature is disabled in the persisted config.
    static func recoilConfig(
        enabled: Bool,
        host: String,
        portText: String,
        existing: RecoilConfig?
    ) throws -> RecoilConfig? {
        guard enabled else { return nil }
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            throw ValidationError(message: "Recoil host cannot be empty.")
        }
        let portText = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = UInt16(portText), port > 0 else {
            throw ValidationError(message: "Recoil port must be a number between 1 and 65535.")
        }
        var config = existing ?? RecoilConfig()
        config.enabled = true
        config.host = host
        config.port = port
        return config
    }

    /// nil means the feature is disabled in the persisted config.
    static func sindenBorderConfig(
        enabled: Bool,
        thicknessText: String,
        existing: SindenBorderConfig?
    ) throws -> SindenBorderConfig? {
        guard enabled else { return nil }
        let thicknessText = thicknessText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let thickness = Double(thicknessText), thickness > 0, thickness < 1 else {
            throw ValidationError(message: "Sinden border thickness must be a number greater than 0 and less than 1.")
        }
        var config = existing ?? SindenBorderConfig()
        config.enabled = true
        config.borderThickness = thickness
        return config
    }

    /// nil means the user cleared every field: fall back to the built-in
    /// defaults. A cleared pair keeps its current assignment; one empty
    /// field of a pair is an error. All device classes start at index 1
    /// (GUNCODE_1 is the first lightgun device, JOYCODE_1 the first
    /// joystick).
    static func mameMappingsConfig(
        gunP1Text: String,
        gunP2Text: String,
        gunStickP1Text: String,
        gunStickP2Text: String,
        fightP1Text: String,
        fightP2Text: String,
        gamepadP1Text: String,
        gamepadP2Text: String,
        existing: MAMEMappingConfig?
    ) throws -> MAMEMappingConfig? {
        let texts = [gunP1Text, gunP2Text, gunStickP1Text, gunStickP2Text, fightP1Text, fightP2Text, gamepadP1Text, gamepadP2Text]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard texts.contains(where: { !$0.isEmpty }) else { return nil }

        func pair(_ p1Text: String, _ p2Text: String, kind: ControllerKind, label: String) throws -> MAMEDeviceAssignment? {
            if p1Text.isEmpty && p2Text.isEmpty { return nil }
            guard let p1 = Int(p1Text), let p2 = Int(p2Text) else {
                throw ValidationError(message: "\(label) device indices must be whole numbers (MAME's device order).")
            }
            let minimum = MAMEMappingResolver.minimumIndex(for: kind)
            guard p1 >= minimum, p2 >= minimum else {
                throw ValidationError(message: "\(label) device indices must be \(minimum) or higher.")
            }
            guard p1 != p2 else {
                throw ValidationError(message: "The two \(label.lowercased()) players need different device indices.")
            }
            return MAMEDeviceAssignment(player1Index: p1, player2Index: p2)
        }

        var config = existing ?? MAMEMappingConfig()
        if let guns = try pair(texts[0], texts[1], kind: .lightGun, label: "Gun mouse") {
            config.lightGun = guns
        }
        if let sticks = try pair(texts[2], texts[3], kind: .lightGun, label: "Gun stick") {
            config.gunSticks = sticks
        } else {
            // Both unassigned: clear the stick pinning so the ctrlr file
            // skips stick sequences again.
            config.gunSticks = nil
        }
        if let sticks = try pair(texts[4], texts[5], kind: .fightPad, label: "Fight stick") {
            config.fightPad = sticks
        }
        if let pads = try pair(texts[6], texts[7], kind: .gamepad, label: "Gamepad") {
            config.gamepad = pads
        }
        return config
    }

    static func cabinetScreenIndex(_ text: String) throws -> Int {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = Int(text), index >= 0 else {
            throw ValidationError(message: "Cabinet screen index must be zero or a positive whole number.")
        }
        return index
    }

    private static func normalizedGroup(_ group: String?) -> String? {
        guard let trimmed = group?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
