import Foundation

/// One release the Total DOS Collection's dat lists, read from its TOSEC
/// style name: "WarCraft II- Tides of Darkness v1.22 (1996)(Blizzard
/// Entertainment Inc.) [Strategy].zip".
struct DOSCenterRelease: Equatable, Sendable {
    /// "WarCraft II: Tides of Darkness": no version, flags or tags, and
    /// TOSEC's "- " for a colon put back.
    var title: String
    var year: String?
    /// The last company named: the original developer or publisher; the
    /// ones before it are reissuers ("Kixx XL, ..., Access Software").
    var publisher: String?
    /// The collection's genre tag: "Action, Racing - Driving".
    var genre: String?
    var isDemo: Bool
    var isCompilation: Bool
}

/// Reads release names. Only game releases parse: the dat also lists
/// manuals, cracks, trainers, cheats and applications, whose last tag is
/// not a genre.
enum DOSCenterReleaseName {
    /// The collection's genre words; a release carries a tag made of them.
    static let genres: Set<String> = [
        "Action", "Strategy", "Adventure", "Simulation", "Educational", "Role-Playing (RPG)",
        "Role-playing (RPG)", "Sports", "Interactive Fiction", "Puzzle", "Cards", "Addon",
        "Compilation", "Racing - Driving", "Trivia", "Chess", "Adult", "Board", "War", "Tennis",
    ]

    /// head, (year...), (publishers), tail.
    private static let shape = try! NSRegularExpression(
        pattern: #"^(.*?)\s*\((\d{4}|\d{3}x|\d{2}xx)[^)]*\)\s*\(((?:[^()]|\([^()]*\))*)\)\s*(.*)$"#
    )
    /// "v1.2", "r930803", "vBeta" at the title's end.
    private static let version = try! NSRegularExpression(pattern: #"(\s+(v|r|rev)[\d.]\S*|\s+v[A-Za-z]+[\d.]*)+$"#)
    /// TOSEC writes a title's colon as "- ", and its sections as " - ".
    private static let colon = try! NSRegularExpression(pattern: #"\s+-\s+|-\s+"#)
    private static let companySuffix = try! NSRegularExpression(
        pattern: #",?\s+(?:Co\.,?\s*|Pty\.?\s+)?(?:Inc|Ltd)\.?(?=,|$)"#,
        options: .caseInsensitive
    )

    static func parse(_ name: String) -> DOSCenterRelease? {
        let bare = name.hasSuffix(".zip") ? String(name.dropLast(4)) : name
        let range = NSRange(bare.startIndex..., in: bare)
        guard let match = shape.firstMatch(in: bare, range: range),
              let head = group(match, 1, in: bare),
              let year = group(match, 2, in: bare),
              let publishers = group(match, 3, in: bare),
              let tail = group(match, 4, in: bare),
              let genre = genreTag(in: tail) else { return nil }
        let title = title(from: head)
        guard !title.isEmpty else { return nil }
        let flags = bracketed(head, open: "(", close: ")").map { $0.lowercased() }
        return DOSCenterRelease(
            title: title,
            year: year.allSatisfy(\.isNumber) ? year : nil,
            publisher: publisher(from: publishers),
            genre: genre,
            isDemo: flags.contains { $0.contains("demo") } || head.range(of: #"\bdemo\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
            isCompilation: genre.contains("Compilation")
        )
    }

    private static func title(from head: String) -> String {
        var title = head
        if let tag = head.range(of: #"\s+[\(\[]"#, options: .regularExpression) {
            title = String(head[..<tag.lowerBound])
        }
        title = replacing(version, in: title, with: "")
        title = replacing(colon, in: title, with: ": ")
        return title.trimmingCharacters(in: .whitespaces)
    }

    /// The first bracketed tag made only of genre words.
    private static func genreTag(in tail: String) -> String? {
        bracketed(tail, open: "[", close: "]").first { tag in
            tag.components(separatedBy: ", ").allSatisfy(genres.contains)
        }
    }

    private static func publisher(from publishers: String) -> String? {
        let bare = replacing(companySuffix, in: publishers, with: "")
        let last = bare.components(separatedBy: ", ").last?.trimmingCharacters(in: .whitespaces)
        return last?.isEmpty == false ? last : nil
    }

    private static func bracketed(_ text: String, open: Character, close: Character) -> [String] {
        var tags: [String] = []
        var rest = Substring(text)
        while let start = rest.firstIndex(of: open), let end = rest[start...].firstIndex(of: close) {
            tags.append(String(rest[rest.index(after: start) ..< end]))
            rest = rest[rest.index(after: end)...]
        }
        return tags
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        Range(match.range(at: index), in: text).map { String(text[$0]) }
    }

    private static func replacing(_ expression: NSRegularExpression, in text: String, with template: String) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}

/// Streams a DOSCenter dat (the Total DOS Collection's tdc_daily.dat,
/// about 330 MB) line by line, handing each game release and its files to
/// `visit`; non-game entries are skipped. Files are reported by name and
/// size only: an unpacked game folder yields both without reading any
/// file, so the same key serves archives and folders.
///
///     game (
///         name "Abuse v1.05 [SW] (1995)(Crack Dot Com) [Action].zip"
///         file ( name ABUSE.EXE size 12345 date 1995/... crc 0A1B2C3D )
///     )
enum DOSCenterDatParser {
    struct File: Equatable, Sendable {
        /// Upper-cased base name: the dat's paths use either separator.
        let name: String
        let size: UInt64
    }

    static func parse(contentsOf url: URL, on disk: FilePartReading, visit: (DOSCenterRelease, [File]) -> Void) throws {
        func part(at offset: UInt64) throws -> Data { try disk.readPart(of: url, at: offset, count: 1 << 20) }
        guard var chunk = try? part(at: 0) else {
            throw DownloadedIndexError.parse("cannot open \(url.lastPathComponent)")
        }
        var offset: UInt64 = 0
        var parser = State()
        var carry: [UInt8] = []
        while !chunk.isEmpty {
            carry.append(contentsOf: chunk)
            var lineStart = 0
            while let newline = carry[lineStart...].firstIndex(of: 0x0A) {
                if let done = parser.line(carry[lineStart ..< newline]) { visit(done.release, done.files) }
                lineStart = newline + 1
            }
            carry.removeFirst(lineStart)
            offset += UInt64(chunk.count)
            chunk = try part(at: offset)
        }
        if !carry.isEmpty, let done = parser.line(carry[...]) { visit(done.release, done.files) }
        if let done = parser.finish() { visit(done.release, done.files) }
        guard parser.sawHeader else { throw DownloadedIndexError.parse("not a DOSCenter dat") }
    }

    /// For tests and small dats held in memory.
    static func parse(_ text: String, visit: (DOSCenterRelease, [File]) -> Void) {
        var parser = State()
        for line in text.split(whereSeparator: \.isNewline) {
            if let done = parser.line(Array(line.utf8)[...]) { visit(done.release, done.files) }
        }
        if let done = parser.finish() { visit(done.release, done.files) }
    }

    /// Line-by-line reader; a line that closes a release hands it back.
    private struct State {
        var sawHeader = false
        var release: DOSCenterRelease?
        var files: [File] = []

        private static let namePrefix = Array("name \"".utf8)
        private static let filePrefix = Array("file ( name ".utf8)
        private static let sizeMarker = Array(" size ".utf8)
        private static let header = Array("DOSCenter".utf8)

        mutating func line(_ raw: ArraySlice<UInt8>) -> (release: DOSCenterRelease, files: [File])? {
            let line = trimmed(raw)
            if !sawHeader, line.starts(with: Self.header) || line.dropFirst(3).starts(with: Self.header) {
                sawHeader = true
            }
            if line.starts(with: Self.filePrefix) {
                if release != nil, let file = file(line.dropFirst(Self.filePrefix.count)) { files.append(file) }
            } else if line.starts(with: Self.namePrefix), line.last == 0x22 {
                let done = finish()
                let name = String(decoding: line.dropFirst(Self.namePrefix.count).dropLast(), as: UTF8.self)
                release = DOSCenterReleaseName.parse(name)
                return done
            } else if line.first == 0x29 {
                return finish()
            }
            return nil
        }

        mutating func finish() -> (release: DOSCenterRelease, files: [File])? {
            defer {
                release = nil
                files = []
            }
            return release.map { ($0, files) }
        }

        /// "ABUSE.EXE size 12345 date ... crc ..." -> (ABUSE.EXE, 12345).
        private func file(_ rest: ArraySlice<UInt8>) -> File? {
            guard let marker = firstRange(of: Self.sizeMarker, in: rest) else { return nil }
            var size: UInt64 = 0
            var position = marker.upperBound
            var digits = 0
            while position < rest.endIndex, (0x30 ... 0x39).contains(rest[position]) {
                size = size &* 10 &+ UInt64(rest[position] - 0x30)
                position += 1
                digits += 1
            }
            guard digits > 0 else { return nil }
            let path = rest[rest.startIndex ..< marker.lowerBound]
            let base = path.lastIndex { $0 == 0x2F || $0 == 0x5C }.map { path[path.index(after: $0)...] } ?? path
            guard !base.isEmpty else { return nil }
            return File(name: String(decoding: base, as: UTF8.self).uppercased(), size: size)
        }

        private func trimmed(_ line: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
            var slice = line
            while let first = slice.first, first == 0x20 || first == 0x09 { slice = slice.dropFirst() }
            while let last = slice.last, last == 0x20 || last == 0x09 || last == 0x0D { slice = slice.dropLast() }
            return slice
        }

        private func firstRange(of needle: [UInt8], in haystack: ArraySlice<UInt8>) -> Range<Int>? {
            guard haystack.count >= needle.count else { return nil }
            var start = haystack.startIndex
            while start + needle.count <= haystack.endIndex {
                if haystack[start] == needle[0], haystack[start ..< start + needle.count].elementsEqual(needle) {
                    return start ..< start + needle.count
                }
                start += 1
            }
            return nil
        }
    }
}
