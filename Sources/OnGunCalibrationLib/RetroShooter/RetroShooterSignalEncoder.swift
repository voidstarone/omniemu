import Foundation

/// One symbol of the string-descriptor side channel the Retro Shooter
/// firmware listens on (vendor hidapi.dll `hhh_hid_clean`/`hhh_hid_write`).
public enum RetroShooterSignalSymbol: Character, Sendable {
    /// GET_DESCRIPTOR(STRING, iManufacturer): shift the command register left.
    case shift = "S"
    /// GET_DESCRIPTOR(STRING, iProduct): set bit 0 of the command register.
    case one = "1"
}

/// Encodes command bytes into side-channel symbols. Pure.
public enum RetroShooterSignalEncoder {
    /// `hhh_hid_clean`: eight shifts zero the 8-bit command register.
    public static let clean = [RetroShooterSignalSymbol](repeating: .shift, count: 8)

    /// `hhh_hid_write` for one byte, MSB first: a set bit emits `one`,
    /// and every bit but the last is followed by `shift`.
    public static func encode(_ byte: UInt8) -> [RetroShooterSignalSymbol] {
        var symbols: [RetroShooterSignalSymbol] = []
        for bit in stride(from: 7, through: 0, by: -1) {
            if byte & (1 << UInt8(bit)) != 0 { symbols.append(.one) }
            if bit > 0 { symbols.append(.shift) }
        }
        return symbols
    }

    /// The firmware register the symbols leave behind (model inferred from
    /// the encoding); used to self-check encodings.
    public static func simulate(_ symbols: [RetroShooterSignalSymbol], from start: UInt8 = 0) -> UInt8 {
        symbols.reduce(start) { register, symbol in symbol == .shift ? register << 1 : register | 1 }
    }

    /// Symbols as text, e.g. "1SS1S1SSSS".
    public static func text(_ symbols: [RetroShooterSignalSymbol]) -> String {
        String(symbols.map(\.rawValue))
    }
}
