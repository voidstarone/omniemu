import Foundation

/// User-chosen MAME input sequences, keyed by MAME port type: "P1_BUTTON1"
/// to "KEYCODE_A OR JOYCODE_1_BUTTON1". The same shape serves both layers
/// of the ctrlr file:
///
/// - global (`AppConfig.mamePortOverrides`): rows of the
///   `<system name="default">` section, applied to every MAME game;
/// - per game (`MAMEGameMapping.ports`): rows of the game's
///   `<system name="<rom>">` section. A port the game does not list falls
///   back to the global row (MAME layers named systems over default).
///
/// A listed port replaces the sequence OmniEmu would otherwise generate for
/// it; a port nobody lists keeps the generated or MAME-default binding.
/// Every stored entry is normalized and valid: invalid entries are
/// rejected by `validated(port:sequence:)` and dropped on decode, so the
/// ctrlr writer never sees text it cannot emit.
struct MAMEPortOverrides: Equatable, Sendable {
    /// Why a row cannot be stored, worded for the editor's error label.
    struct ValidationError: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    /// Port type to input sequence, both normalized.
    private(set) var sequences: [String: String]

    /// Keeps the valid entries of `sequences`, normalized.
    init(_ sequences: [String: String] = [:]) {
        var valid: [String: String] = [:]
        for (port, sequence) in sequences {
            guard let entry = try? Self.validated(port: port, sequence: sequence) else { continue }
            valid[entry.port] = entry.sequence
        }
        self.sequences = valid
    }

    var isEmpty: Bool { sequences.isEmpty }

    subscript(port: String) -> String? {
        sequences[port]
    }

    /// The overrides in port order, for display and deterministic output.
    var sorted: [(port: String, sequence: String)] {
        sequences.sorted { $0.key < $1.key }.map { (port: $0.key, sequence: $0.value) }
    }

    // MARK: - Validation

    /// MAME port types are upper-case tokens: P1_BUTTON1, COIN1, TILT.
    private static let portCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")

    /// Input sequences are code tokens joined by spaces: KEYCODE_A,
    /// JOYCODE_1_BUTTON1, GUNCODE_2_X, OR, NOT, NONE.
    private static let sequenceCharacters = portCharacters.union(CharacterSet(charactersIn: " "))

    /// The normalized entry for one edited row: both fields trimmed and
    /// upper-cased, runs of whitespace in the sequence collapsed. Throws
    /// when either field is empty or holds characters MAME tokens never
    /// use (which also keeps the ctrlr XML well formed).
    static func validated(port: String, sequence: String) throws -> (port: String, sequence: String) {
        let port = port.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let sequence = sequence
            .uppercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !port.isEmpty else {
            throw ValidationError(message: String(localized: "Enter a MAME port, such as P1_BUTTON1."))
        }
        guard port.unicodeScalars.allSatisfy(portCharacters.contains) else {
            throw ValidationError(message: String(localized: "\(port) is not a MAME port name: use letters, digits and underscores, such as P1_BUTTON1."))
        }
        guard !sequence.isEmpty else {
            throw ValidationError(message: String(localized: "Enter an input sequence for \(port), such as KEYCODE_A or JOYCODE_1_BUTTON1 (NONE unbinds it)."))
        }
        guard sequence.unicodeScalars.allSatisfy(sequenceCharacters.contains) else {
            throw ValidationError(message: String(localized: "The sequence for \(port) can only hold MAME input codes separated by spaces, such as KEYCODE_A OR JOYCODE_1_BUTTON1."))
        }
        return (port, sequence)
    }

    /// Ports the editors offer in their port pickers: the player ports
    /// the ctrlr generator writes. Any other MAME port can be typed.
    static let suggestedPorts: [String] = {
        var ports: [String] = []
        for player in 1...2 {
            let p = "P\(player)"
            ports += ["UP", "DOWN", "LEFT", "RIGHT"].map { "\(p)_JOYSTICK_\($0)" }
            ports += (1...8).map { "\(p)_BUTTON\($0)" }
            ports += ["\(p)_LIGHTGUN_X", "\(p)_LIGHTGUN_Y"]
        }
        return ports
    }()
}

/// Stored as a plain dictionary (port to sequence) so the config and the
/// per-game JSON read naturally.
extension MAMEPortOverrides: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(try container.decode([String: String].self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(sequences)
    }
}
