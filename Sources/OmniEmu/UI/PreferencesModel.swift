import Foundation

/// Pure, AppKit-free helpers behind the Preferences UI. Keeping argument
/// parsing and config mutation here makes the window controller a thin view
/// layer and lets the behavior be unit tested without a running UI.
enum PreferencesModel {
    /// `frame` shrunk to fit `visible` (never below `minimum` unless the
    /// screen itself is smaller) and moved so all of it is on screen.
    static func frame(_ frame: NSRect, fittingIn visible: NSRect, minimum: NSSize) -> NSRect {
        let width = min(max(frame.width, minimum.width), visible.width)
        let height = min(max(frame.height, minimum.height), visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - width)
        // Keep the title bar where it was when the window only shrinks.
        let y = min(max(frame.maxY - height, visible.minY), visible.maxY - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }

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

    /// Expands "~" in a platform's folders.
    static func normalizedPlatform(_ platform: PlatformConfig) -> PlatformConfig {
        var copy = platform
        copy.gameDirectories = platform.gameDirectories.map(expandPath)
        copy.artworkDirectories = platform.artworkDirectories.map(expandPath)
        return copy
    }

    /// Disabled keeps the existing settings (gun slots, screen mode, host
    /// and port) with `enabled` off, so turning recoil off and on again
    /// loses nothing; the host and port fields are not read. nil — the
    /// other "disabled" representation — only when there is nothing to keep.
    static func recoilConfig(
        enabled: Bool,
        host: String,
        portText: String,
        existing: RecoilConfig?
    ) throws -> RecoilConfig? {
        guard enabled else {
            guard var disabled = existing else { return nil }
            disabled.enabled = false
            return disabled
        }
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            throw ValidationError(message: String(localized: "Recoil host cannot be empty."))
        }
        let portText = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = UInt16(portText), port > 0 else {
            throw ValidationError(message: String(localized: "Recoil port must be a number between 1 and 65535."))
        }
        var config = existing ?? RecoilConfig()
        config.enabled = true
        config.host = host
        config.port = port
        return config
    }

    /// Disabled keeps the existing settings (border thickness) with
    /// `enabled` off; the thickness field is not read. nil only when there
    /// is nothing to keep.
    static func sindenBorderConfig(
        enabled: Bool,
        thicknessText: String,
        existing: SindenBorderConfig?
    ) throws -> SindenBorderConfig? {
        guard enabled else {
            guard var disabled = existing else { return nil }
            disabled.enabled = false
            return disabled
        }
        let thicknessText = thicknessText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let thickness = Double(thicknessText), thickness > 0, thickness < 1 else {
            throw ValidationError(message: String(localized: "Sinden border thickness must be a number greater than 0 and less than 1."))
        }
        var config = existing ?? SindenBorderConfig()
        config.enabled = true
        config.borderThickness = thickness
        return config
    }

    /// Display label of a mapping row in validation messages.
    private static let gunMouseLabel = String(localized: "Gun mouse")
    private static let fightStickLabel = String(localized: "Fight stick")
    private static let gamepadLabel = String(localized: "Gamepad")

    /// nil means the user cleared every field: fall back to the built-in
    /// defaults. A cleared pair keeps its current assignment;
    /// one empty field of a pair is an
    /// error. All device classes start at index 1 (GUNCODE_1 is the first
    /// lightgun device, JOYCODE_1 the first joystick).
    static func mameMappingsConfig(
        draft: MAMEMappingDraft,
        existing: MAMEMappingConfig?
    ) throws -> MAMEMappingConfig? {
        guard !draft.isBlank else { return nil }

        var config = existing ?? MAMEMappingConfig()
        if let guns = try deviceAssignment(draft.pair(for: .lightGun), kind: .lightGun, label: gunMouseLabel) {
            config.lightGun = guns
        }
        if let sticks = try deviceAssignment(draft.pair(for: .fightPad), kind: .fightPad, label: fightStickLabel) {
            config.fightPad = sticks
        }
        if let pads = try deviceAssignment(draft.pair(for: .gamepad), kind: .gamepad, label: gamepadLabel) {
            config.gamepad = pads
        }
        return config
    }

    /// Validates one player pair; nil when the pair is blank.
    private static func deviceAssignment(
        _ pair: MAMEMappingDraft.Pair,
        kind: ControllerKind,
        label: String
    ) throws -> MAMEDeviceAssignment? {
        let pair = pair.trimmed
        if pair.player1.isEmpty && pair.player2.isEmpty { return nil }
        guard let p1 = Int(pair.player1), let p2 = Int(pair.player2) else {
            throw ValidationError(message: String(localized: "\(label) device indices must be whole numbers (MAME's device order)."))
        }
        let minimum = MAMEMappingResolver.minimumIndex(for: kind)
        guard p1 >= minimum, p2 >= minimum else {
            throw ValidationError(message: String(localized: "\(label) device indices must be \(minimum) or higher."))
        }
        guard p1 != p2 else {
            throw ValidationError(message: String(localized: "\(label): the two players need different device indices."))
        }
        return MAMEDeviceAssignment(player1Index: p1, player2Index: p2)
    }

    /// One line per emulator whose executable is unset or unusable.
    /// `isExecutable` is injected so the rule is testable without files.
    static func executableIssues(
        emulators: [EmulatorConfig],
        isExecutable: (String) -> Bool
    ) -> [String] {
        emulators.compactMap { emulator in
            let path = expandPath(emulator.executable)
            if path.isEmpty {
                return String(localized: "\(emulator.displayName): no executable selected")
            }
            guard isExecutable(path) else {
                return String(localized: "\(emulator.displayName): \(path) is missing or not executable")
            }
            return nil
        }
    }

    static func cabinetScreenIndex(_ text: String) throws -> Int {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = Int(text), index >= 0 else {
            throw ValidationError(message: String(localized: "The full-screen display must be zero or a positive whole number."))
        }
        return index
    }

    /// Takes a decimal point as well as a comma, whatever the region.
    static func coinPrice(_ text: String, currency: String?) throws -> CoinPriceChoice {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return CoinPriceChoice(currency: currency) }
        guard text.wholeMatch(of: /[0-9]{1,7}([.,][0-9]{1,3})?/) != nil,
              let amount = Decimal(string: text.replacing(",", with: "."), locale: Locale(identifier: "en_US_POSIX")), amount > 0
        else {
            throw ValidationError(message: String(localized: "The price of a coin must be a number above zero."))
        }
        return CoinPriceChoice(amount: amount, currency: currency)
    }

    private static func normalizedGroup(_ group: String?) -> String? {
        guard let trimmed = group?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
