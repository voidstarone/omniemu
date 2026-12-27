import Foundation

/// Bracketed and parenthesized tags in dump file names:
/// "Wreckfest [0123456789ABCDEF][v0]", "Killer7 (Europe) (Disc 1)".
enum FileNameTags {
    private static let pattern = #"\[[^\]]*\]|\([^)]*\)"#

    /// The contents of every tag, in order.
    static func tags(in name: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: name, range: NSRange(name.startIndex..., in: name))
            .compactMap { Range($0.range, in: name) }
            .map { name[$0].dropFirst().dropLast().trimmingCharacters(in: .whitespaces) }
    }

    /// The name without its tags, underscores read as spaces, otherwise
    /// spelled as the file spells it. Empty when it is nothing but tags.
    static func removing(from name: String) -> String {
        name
            .replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
