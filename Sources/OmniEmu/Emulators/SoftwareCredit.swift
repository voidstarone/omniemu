import Foundation

/// Who makes a core or other software OmniEmu uses, and on what terms. For
/// cores, as libretro's core info files state it
/// (https://github.com/libretro/libretro-core-info).
struct SoftwareCredit: Hashable, Sendable {
    let authors: [String]
    let license: String
    /// The project's own page.
    let website: String
    /// The license's own page, for a license that asks for a link to it.
    var licensePage: String?

    /// The makers as a sentence lists them.
    var makers: String { authors.formatted(.list(type: .and)) }

    /// Thanks the makers, and whoever hosts the download, with links to both.
    func thanks(for coreName: String, from source: LibretroCoreSource? = .libretro) -> AttributedString {
        let core = AttributedString.link(coreName, to: website)
        let host = source.map { AttributedString.link($0.name, to: $0.website) }
        let text = host.map {
            AttributedString(localized: "Thanks to \(makers) for making \(core), and to \($0) for building and hosting it.")
        } ?? AttributedString(localized: "Thanks to \(makers) for making \(core).")
        return text + AttributedString(" " + licenseText)
    }

    var licenseText: String { String(localized: "License: \(license)") }
}

/// The project that ports, builds and hosts the cores.
enum Libretro {
    static let name = "libretro"
    static let website = "https://www.libretro.com"
}

extension AttributedString {
    static func link(_ text: String, to address: String) -> AttributedString {
        var link = AttributedString(text)
        link.link = URL(string: address)
        return link
    }
}
