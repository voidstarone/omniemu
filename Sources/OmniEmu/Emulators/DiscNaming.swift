import Foundation

/// Title and file-name conventions for disc-based console games, shared by
/// the PCSX2, DuckStation and RPCS3 providers.
enum DiscNaming {
    /// Region tags stripped from the end of Redump-style names, plus the
    /// short spellings other dumps use ("BloodRayne (EU)").
    private static let regionPattern =
        #"\s*\((USA|Europe|Japan|World|Australia|Asia|Korea|China|Spain|France|Germany|Italy|Russia|Netherlands|Sweden|Poland|Brazil|Canada|Unknown|US|EU|UK|JP)\)$"#

    /// A disc serial in a tag, any spelling: "(NPUB30394)", "(SLUS_209.15)".
    private static let serialTagPattern = #"\s*\([A-Z]{4}[-_]?\d{3}\.?\d{2}\)"#

    /// Short region tags -> the Redump spelling the game databases use.
    private static let redumpRegions = ["US": "USA", "EU": "Europe", "UK": "Europe", "JP": "Japan"]

    /// "Metal Gear Solid 3 (USA).iso" -> "Metal Gear Solid 3".
    /// Strips browser duplicate suffixes and region tags, turns separators
    /// into spaces, title-cases. Multi-disc tags like "(Disc 1)" are kept so
    /// each disc stays distinguishable in the library.
    nonisolated static func prettify(_ raw: String) -> String {
        var name = raw
            .replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
            // A serial tag ("[NPUB30394]", "(SLUS-20915)") is the game's
            // serial, not part of its title.
            .replacingOccurrences(of: serialTagPattern, with: "", options: .regularExpression)
        // Re-downloads append "(1)", "(2)"; strip first so a following
        // region tag still matches.
        while let stripped = GameDefinition.duplicateStripped(name), stripped != name {
            name = stripped
        }
        // A trailing "(Disc N)" tag blocks region stripping at end of string;
        // set it aside, strip the region, then re-append.
        var discTag: String?
        if let match = name.firstMatch(of: /\s*\(Disc \d+\)$/) {
            discTag = String(name[match.range])
            name.removeSubrange(match.range)
        }
        name = name.replacingOccurrences(
            of: regionPattern,
            with: "",
            options: .regularExpression
        )
        if let discTag {
            name += discTag
        }
        let words = name
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
        guard !words.isEmpty else { return raw }
        return words
            .map { titleCaseWord($0) }
            .joined(separator: " ")
    }

    /// Region tag from the end of a Redump-style name, extension or not:
    /// "Point Blank (USA).chd" -> "USA", "Point Blank.chd" -> nil. Short
    /// tags come back in Redump spelling: "(EU)" -> "Europe".
    /// A trailing "(Disc N)" tag is skipped, mirroring `prettify`.
    nonisolated static func region(in raw: String) -> String? {
        var name = URL(fileURLWithPath: raw).deletingPathExtension().lastPathComponent
        if let discTag = name.range(of: #"\s*\(Disc \d+\)$"#, options: .regularExpression) {
            name.removeSubrange(discTag)
        }
        return trailingRegion(of: name)
    }

    /// What one tag of a name says without its brackets: "EU" -> "Europe",
    /// "Rev 1" -> nil.
    nonisolated static func region(ofTag tag: String) -> String? {
        trailingRegion(of: "(\(tag.trimmingCharacters(in: .whitespaces)))")
    }

    private nonisolated static func trailingRegion(of name: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: regionPattern) else { return nil }
        let range = NSRange(name.startIndex..., in: name)
        guard let match = regex.firstMatch(in: name, range: range),
              match.numberOfRanges > 1,
              let capture = Range(match.range(at: 1), in: name) else { return nil }
        let region = String(name[capture])
        return redumpRegions[region] ?? region
    }

    /// Disc markers in the spellings dumps use: "(Disc 2)", "disc 1",
    /// "[disc1of2]", "CD2", "(Disc 1 of 3)".
    private static let discTagPattern =
        #"(?i)\s*[\(\[]?\b(?:disc|disk|cd)\s*(\d+)(?:\s*of\s*\d+)?[\)\]]?"#

    /// The disc number a file or title names: "Final Fantasy VII (USA)
    /// (Disc 2).chd" -> 2, "Metal Gear Solid disc 1" -> 1; nil for a
    /// single-disc game.
    nonisolated static func discNumber(in raw: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: discTagPattern) else { return nil }
        let range = NSRange(raw.startIndex..., in: raw)
        guard let match = regex.firstMatch(in: raw, range: range),
              let capture = Range(match.range(at: 1), in: raw) else { return nil }
        return Int(raw[capture])
    }

    /// The title without its disc marker, so every disc of a set shares
    /// one name: "Final Fantasy VII (Disc 1)" -> "Final Fantasy VII".
    nonisolated static func removingDiscTag(_ title: String) -> String {
        let stripped = title
            .replacingOccurrences(of: discTagPattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return stripped.isEmpty ? title : stripped
    }

    /// Title-cases one space-split token, preserving leading brackets and
    /// words that are already proper ("Disc", "Metal") or all-caps acronyms
    /// ("III", "USA").
    private static func titleCaseWord(_ word: Substring) -> String {
        let prefix = word.prefix(while: { $0 == "(" || $0 == "[" })
        let rest = word.dropFirst(prefix.count)
        guard let first = rest.first else { return String(word) }
        if rest.allSatisfy(\.isUppercase), rest.count <= 4 { return String(word) }
        if first.isUppercase, rest.dropFirst().allSatisfy(\.isLowercase) { return String(word) }
        return String(prefix) + String(first).uppercased() + rest.dropFirst().lowercased()
    }
}
