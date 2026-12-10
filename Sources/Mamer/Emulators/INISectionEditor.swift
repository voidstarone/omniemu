import Foundation

/// Line-based edits of whole `[Section]` blocks in an INI document,
/// leaving every other line (comments, ordering, spacing) untouched.
/// Emulator configs are user-owned files; rewriting through a parser
/// would reorder or drop content the user cares about.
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
        let block = ["[\(name)]"] + body
        if let range = sectionRange(name, in: lines) {
            let followedBySection = range.upperBound < lines.count
            lines.replaceSubrange(range, with: block + (followedBySection ? [""] : []))
        } else {
            lines = trimmedTrailingBlanks(lines)
            if !lines.isEmpty { lines.append("") }
            lines += block
        }
        return lines.joined(separator: "\n") + "\n"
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
