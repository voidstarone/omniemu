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
