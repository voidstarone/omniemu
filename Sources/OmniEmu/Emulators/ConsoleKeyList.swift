import CryptoKit
import Foundation

/// The encryption keys in a text file of the user's, one of 32 hexadecimal
/// digits per line. OmniEmu knows the ones it looks for by their hashes only.
struct ConsoleKeyList: Equatable, Sendable {
    static let fileTypes: Set<String> = ["txt", "key", "keys"]
    /// No list of keys is nearly as long.
    static let maximumSize = 1 << 20
    private static let keyLength = 16

    /// In the order they are listed, each once.
    private(set) var keys: [Data] = []

    init(text: Data) {
        for line in String(decoding: text, as: UTF8.self).split(whereSeparator: \.isNewline) {
            Self.key(in: line).map { append($0) }
        }
    }

    /// One a console's dump holds, such as the Wii U's otp.bin: whatever in it
    /// has the hash.
    init(dump: Data, keyWithHash hash: String) {
        let bytes = [UInt8](dump)
        for start in stride(from: 0, through: bytes.count - Self.keyLength, by: Self.keyLength) {
            let key = Data(bytes[start ..< start + Self.keyLength])
            if Self.hash(of: key) == hash {
                append(key)
                return
            }
        }
    }

    func contains(hash: String) -> Bool { keys.contains { Self.hash(of: $0) == hash } }

    mutating func add(_ other: ConsoleKeyList) { other.keys.forEach { append($0) } }

    /// As the cores read it.
    var text: Data { Data(keys.map { Self.hex($0) + "\n" }.joined().utf8) }

    private mutating func append(_ key: Data) {
        if !keys.contains(key) { keys.append(key) }
    }

    /// Takes "0011…", "00 11 …", "0x00, 0x11, …" and "name = 0011…"; the rest
    /// of a line may be a comment.
    private static func key(in line: Substring) -> Data? {
        let value = line.prefix { $0 != "#" && $0 != ";" }.split(separator: "=").last ?? ""
        let digits = value.replacing("0x", with: "").replacing("0X", with: "").filter { !$0.isWhitespace && !",-_".contains($0) }
        guard digits.count == keyLength * 2, digits.allSatisfy(\.isHexDigit) else { return nil }
        let nibbles = digits.compactMap(\.hexDigitValue)
        return Data(stride(from: 0, to: nibbles.count, by: 2).map { UInt8(nibbles[$0] << 4 | nibbles[$0 + 1]) })
    }

    private static func hash(of key: Data) -> String { hex(Data(SHA256.hash(data: key))) }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}
