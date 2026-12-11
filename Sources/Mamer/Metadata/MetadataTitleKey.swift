import Foundation

/// The form two spellings of one game's title share, for the sources
/// matched by title: the library's normalized title (no region tags,
/// articles or punctuation) with roman sequel numbers as digits, so
/// "Time Crisis 2" finds "Time Crisis II". A lone "i" stays a word.
enum MetadataTitleKey {
    private static let numerals = [
        "ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9", "x": "10",
    ]

    static func make(_ title: String) -> String {
        GameGrouping.normalizedTitle(title)
            .split(separator: " ")
            .map { numerals[String($0)] ?? String($0) }
            .joined(separator: " ")
    }
}
