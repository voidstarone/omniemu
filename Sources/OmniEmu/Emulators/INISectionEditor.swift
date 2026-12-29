import Foundation

/// Line-based edits of whole `[Section]` blocks in an INI document,
/// leaving every other line (comments, ordering, spacing) untouched.
/// Emulator configs are user-owned files; rewriting through a parser
/// would reorder or drop content the user cares about.
///
/// The document's layout survives an edit: the line ending is the one the
/// text already uses (CRLF stays CRLF; LF, and any text with no line break
/// yet, uses LF) and a document that does not end in a newline still does
/// not. A file mixing both endings is written back with its first line's
/// ending throughout. Text that is empty ends in a newline once a section
/// has been written.
enum INISectionEditor {
    /// The body lines of `[name]` (everything up to the next section
    /// header, trailing blank lines dropped), or nil when absent.
    nonisolated static func body(ofSection name: String, in text: String) -> [String]? {
        let lines = splitLines(text)
        guard let range = sectionRange(name, in: lines) else { return nil }
        return trimmedTrailingBlanks(Array(lines[(range.lowerBound + 1)..<range.upperBound]))
    }

    /// `text` with `[name]`'s body replaced by `body`. A missing section
    /// is appended at the end. One blank line separates the section from
    /// whatever follows it.
    nonisolated static func replacingSection(_ name: String, body: [String], in text: String) -> String {
        var lines = splitLines(text)
        let layout = Layout(of: text)
        let block = ["[\(name)]"] + body
        if let range = sectionRange(name, in: lines) {
            let followedBySection = range.upperBound < lines.count
            lines.replaceSubrange(range, with: block + (followedBySection ? [""] : []))
        } else {
            lines = trimmedTrailingBlanks(lines)
            if !lines.isEmpty { lines.append("") }
            lines += block
        }
        return layout.join(lines)
    }

    /// How a document separates and ends its lines.
    private struct Layout {
        let lineEnding: String
        let endsWithNewline: Bool

        init(of text: String) {
            // Inspect the UTF-8 view: String treats "\r\n" as one
            // Character, so Character-based suffix checks cannot see a
            // bare "\n" at the end of a CRLF line.
            let utf8 = text.utf8
            if let newline = utf8.firstIndex(of: 0x0A),
               newline > utf8.startIndex,
               utf8[utf8.index(before: newline)] == 0x0D {
                lineEnding = "\r\n"
            } else {
                lineEnding = "\n"
            }
            endsWithNewline = utf8.isEmpty || utf8.last == 0x0A
        }

        func join(_ lines: [String]) -> String {
            lines.joined(separator: lineEnding) + (endsWithNewline ? lineEnding : "")
        }
    }

    /// Index range of a section: its header line up to (not including)
    /// the next header, or the end of the document.
    private nonisolated static func sectionRange(_ name: String, in lines: [String]) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { headerName($0) == name }) else { return nil }
        let end = lines[(start + 1)...].firstIndex(where: { headerName($0) != nil }) ?? lines.count
        return start..<end
    }

    private nonisolated static func headerName(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count >= 2 else { return nil }
        return String(trimmed.dropFirst().dropLast())
    }

    private nonisolated static func splitLines(_ text: String) -> [String] {
        var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    private nonisolated static func trimmedTrailingBlanks(_ lines: [String]) -> [String] {
        var lines = lines
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        return lines
    }
}
