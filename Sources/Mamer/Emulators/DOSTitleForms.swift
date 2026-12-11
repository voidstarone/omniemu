import Foundation

/// How DOS titles and archive names are compared.
enum DOSTitleForms {
    /// The key that groups one game's releases across both catalogs:
    /// `TitleSearch`'s words (case, punctuation, tags in parentheses and
    /// "the" folded away, sequel numerals as digits) without "demo", so a
    /// demo counts as the game it shows. Empty for titles with no Latin
    /// letters or digits.
    static func familyKey(_ title: String) -> String {
        TitleSearch.keyWords(title).filter { $0 != "demo" }.joined(separator: " ")
    }

    /// The spellings an archive could be named after, words run together:
    /// the whole title, the part before its first colon and the part after
    /// its last ("Star Wars: Dark Forces" -> "starwarsdarkforces",
    /// "starwars", "darkforces"), each with sequel numerals as digits and
    /// as written ("warcraft2", "warcraftii"; "xwing", not "10wing").
    static func archiveForms(of title: String) -> Set<String> {
        let untagged = removingTags(title)
        let sections = untagged.components(separatedBy: ":")
        var forms: Set<String> = []
        for words in [TitleSearch.words, rawWords] as [(String) -> [String]] {
            forms.insert(words(untagged).joined())
            if sections.count > 1 {
                forms.insert(words(sections[0]).joined())
                forms.insert(words(sections[sections.count - 1]).joined())
            }
        }
        forms.remove("")
        return forms
    }

    /// An archive's name as a query: its words run together, without a
    /// pack prefix ("DOSBOX_WAR2" -> "war2") and without a release year,
    /// which is returned apart ("Under_a_Killing_Moon_1994" ->
    /// "underakillingmoon", "1994").
    static func archiveQuery(_ name: String) -> (text: String, year: String?) {
        var bare = name.replacingOccurrences(of: "^dosbox[ _-]+", with: "", options: [.regularExpression, .caseInsensitive])
        var year: String?
        if let range = bare.range(of: #"(19[89]\d|20[0-2]\d)"#, options: .regularExpression) {
            year = String(bare[range])
            bare.removeSubrange(range)
        }
        return (rawWords(bare).joined(), year)
    }

    /// The query without what archive names add after a title: a version
    /// or episode number and a "demo", "dos", "sw" or plural "s"
    /// ("doom19s" -> "doom", "lemmdemo" -> "lemm"). Short queries stay.
    static func stem(_ query: String) -> String {
        guard query.count > 4 else { return query }
        return query.replacingOccurrences(of: #"\d*(demo|dos|sw|s)?$"#, with: "", options: .regularExpression)
    }

    /// Whether `abbreviation` reads as a shortening of `form`: same first
    /// letter, its letters in order, and long enough not to fit anything
    /// ("needfspd" in "needforspeed", "war2" in "warcraft2").
    static func abbreviates(_ abbreviation: String, _ form: String) -> Bool {
        guard abbreviation.count >= 4,
              Double(abbreviation.count) >= 0.3 * Double(form.count),
              abbreviation.first == form.first else { return false }
        var remaining = Substring(form)
        for character in abbreviation {
            guard let found = remaining.firstIndex(of: character) else { return false }
            remaining = remaining[remaining.index(after: found)...]
        }
        return true
    }

    /// Folded words without "the", numerals as written.
    private static func rawWords(_ text: String) -> [String] {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: " and ")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0 != "the" && $0.unicodeScalars.allSatisfy(\.isASCII) }
    }

    private static func removingTags(_ title: String) -> String {
        title.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
    }
}
