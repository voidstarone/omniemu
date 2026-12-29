import XCTest
@testable import OmniEmu

/// Checks the string catalogs themselves, so text added without its
/// translations is noticed before anybody sees English in a German window.
/// `Scripts/sync-strings.sh` brings new text into the catalogs.
final class LocalizationTests: XCTestCase {
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            var shouldTranslate: Bool?
            var extractionState: String?
            var localizations: [String: Localization]?
        }

        struct Localization: Decodable {
            struct Unit: Decodable {
                let state: String
                let value: String
            }

            struct Variations: Decodable {
                let plural: [String: Localization]
            }

            var stringUnit: Unit?
            var variations: Variations?

            var units: [Unit] {
                [stringUnit].compactMap { $0 } + (variations?.plural.values.flatMap(\.units) ?? [])
            }
        }

        let strings: [String: Entry]
    }

    private static let languages = ["de", "en-GB", "es", "fr", "it", "ja", "pt-BR"]

    private func catalog(_ path: String) throws -> Catalog {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Catalog.self, from: RealDisk.files.readData(from: root.appendingPathComponent(path)))
    }

    private func catalogs() throws -> [Catalog] {
        try ["Sources/OmniEmu/Resources/Localizable.xcstrings", "Sources/OmniEmuPlayer/Localizable.xcstrings"].map(catalog)
    }

    func testEveryTextIsTranslatedIntoEveryLanguage() throws {
        for catalog in try catalogs() {
            XCTAssertFalse(catalog.strings.isEmpty)
            for (key, entry) in catalog.strings where entry.shouldTranslate != false && entry.extractionState != "stale" {
                for language in Self.languages {
                    let units = entry.localizations?[language]?.units ?? []
                    XCTAssertFalse(units.isEmpty, "\(language) lacks “\(key)”")
                    XCTAssertTrue(units.allSatisfy { $0.state == "translated" && !$0.value.isEmpty }, "\(language): “\(key)” is not finished")
                }
            }
        }
    }

    /// A placeholder that is missing, or of another type, shows the wrong
    /// value or crashes.
    func testTranslationsKeepThePlaceholders() throws {
        for catalog in try catalogs() {
            for (key, entry) in catalog.strings {
                for (language, localization) in entry.localizations ?? [:] {
                    for unit in localization.units {
                        XCTAssertEqual(placeholders(in: unit.value), placeholders(in: key), "\(language): “\(key)”")
                    }
                }
            }
        }
    }

    func testTheAppCarriesEveryLanguage() {
        XCTAssertTrue(Set(Bundle.main.localizations).isSuperset(of: Self.languages))
    }

    func testCountsAgreeWithTheirNoun() {
        XCTAssertEqual(String(localized: "\(1) games"), "1 game")
        XCTAssertEqual(String(localized: "\(2) games"), "2 games")
    }

    /// Placeholders by argument position, whether or not they are numbered.
    private func placeholders(in text: String) -> [Int: String] {
        var found: [Int: String] = [:]
        var next = 1
        for match in text.replacing("%%", with: "").matches(of: /%(?:(\d+)\$)?(@|lld)/) {
            let position = match.output.1.flatMap { Int($0) } ?? next
            next += 1
            found[position] = String(match.output.2)
        }
        return found
    }
}
