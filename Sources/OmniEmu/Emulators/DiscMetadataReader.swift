import Foundation

/// Reads PlayStation disc metadata: the game serial embedded in a disc
/// image, the title embedded in a PBP archive header, and serials embedded
/// in file names (Redump-style names sometimes carry them).
/// Not tied to an actor: reads block on disk I/O and run off the main actor.
protocol DiscMetadataReading: Sendable {
    /// Serial from the disc image itself (SYSTEM.CNF inside the ISO9660
    /// filesystem). Supports 2048-byte sectors and raw 2352-byte CD
    /// sectors in Mode 1 and Mode 2 Form 1.
    /// Returns nil for formats without a plain ISO9660 layout (chd, cso, cue).
    func serial(in url: URL) -> String?
    /// Title stored in the PBP header; nil when the file is not a PBP.
    func pbpTitle(in url: URL) -> String?
}

/// One disc serial, e.g. "SLUS-20915".
enum DiscSerial {
    /// Serial embedded in a file name: "Foo (SLUS-20915).iso" -> "SLUS-20915",
    /// or a bare title id in a tag: "Foo [NPUB30394].iso" -> "NPUB-30394".
    static func fromFilename(_ name: String) -> String? {
        serial(in: name, matching: embeddedPattern, scope: .anywhere)
            ?? serial(in: name, matching: taggedBarePattern, scope: .anywhere)
    }

    /// Serial from a bare string such as a folder name: "BCUS98128" ->
    /// "BCUS-98128"; nil when the string does not look like a serial.
    static func fromBare(_ value: String) -> String? {
        serial(in: value, matching: barePattern, scope: .whole)
    }

    /// Serial from a key-like string in any common spelling:
    /// "SLUS-20915", the disc's own "SLUS_209.15", or bare "SLUS20915".
    static func fromAny(_ value: String) -> String? {
        serial(in: value, matching: anySpellingPattern, scope: .whole)
    }

    /// Serial from a SYSTEM.CNF boot line ("BOOT2 = cdrom0:\SLUS_209.15;1").
    static func fromSystemCNF(_ contents: String) -> String? {
        serial(in: contents, matching: embeddedPattern, scope: .anywhere)
    }

    static func normalized(prefix: String, number: String, version: String) -> String {
        "\(prefix)-\(number)\(version)"
    }

    // MARK: - The one matcher

    /// Every serial pattern captures the same three groups: the four-letter
    /// prefix, the first three digits and the last two.
    private typealias SerialPattern = Regex<(Substring, Substring, Substring, Substring)>

    /// Whether a pattern may sit anywhere in the text or must be all of it.
    private enum MatchScope {
        case anywhere
        case whole
    }

    /// Separated spelling inside longer text: "SLUS-20915", "SLUS_209.15".
    /// (Computed: `Regex` is not `Sendable`, so it cannot be a static let.)
    private static var embeddedPattern: SerialPattern { /([A-Z]{4})[_-](\d{3})[._-]?(\d{2})/ }
    /// Undecorated spelling in brackets or parentheses: "[NPUB30394]".
    /// Only in a tag: loose in a name, nine characters could be a word.
    private static var taggedBarePattern: SerialPattern { /[\[(]([A-Z]{4})(\d{3})(\d{2})[\])]/ }
    /// Undecorated spelling: "BCUS98128".
    private static var barePattern: SerialPattern { /([A-Z]{4})(\d{3})(\d{2})/ }
    /// Any spelling, separators optional.
    private static var anySpellingPattern: SerialPattern { /([A-Z]{4})[-_]?(\d{3})\.?(\d{2})/ }

    private static func serial(in text: String, matching pattern: SerialPattern, scope: MatchScope) -> String? {
        let match: SerialPattern.Match?
        switch scope {
        case .anywhere: match = text.firstMatch(of: pattern)
        case .whole: match = text.wholeMatch(of: pattern)
        }
        guard let match else { return nil }
        return normalized(prefix: String(match.1), number: String(match.2), version: String(match.3))
    }
}

/// Reads SYSTEM.CNF from the image's ISO9660 root for the serial, and the
/// PBP header for the title.
struct DiscMetadataReader: DiscMetadataReading {
    /// SYSTEM.CNF is a few lines; anything larger is not one.
    private static let maxSystemCNFSize = 64 * 1024

    private let files: DiscFileReading
    private let parts: FilePartReading

    /// - Parameters:
    ///   - files: what is inside disc images.
    ///   - parts: the archives themselves.
    init(files: DiscFileReading, parts: FilePartReading) {
        self.files = files
        self.parts = parts
    }

    func serial(in url: URL) -> String? {
        files.contents(ofFile: "SYSTEM.CNF", inImage: url, maxBytes: Self.maxSystemCNFSize)
            .map { String(decoding: $0, as: UTF8.self) }
            .flatMap(DiscSerial.fromSystemCNF)
    }

    func pbpTitle(in url: URL) -> String? {
        guard url.pathExtension.lowercased() == "pbp" else { return nil }
        // PBP header: magic (4), version (4), file offsets (8 * 4). The
        // title field is 128 bytes of UTF-8 at offset 0x30.
        guard let header = try? parts.readPart(of: url, at: 0, count: 0x30 + 128), header.count >= 0x30 + 128 else { return nil }
        guard header[0] == 0x00, header[1] == 0x50, header[2] == 0x42, header[3] == 0x50 else { return nil } // "\0PBP"
        let titleBytes = header[0x30 ..< 0x30 + 128].prefix { $0 != 0 }
        guard !titleBytes.isEmpty else { return nil }
        return String(decoding: titleBytes, as: UTF8.self)
    }
}
