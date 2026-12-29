import Foundation

/// What the About panel says of the cores that run games inside Mamer, and
/// of the work Mamer itself is built on.
/// AppKit-free; `AboutPanelPresenterImpl` gives it its looks.
struct AboutCredits: Equatable {
    struct Entry: Equatable {
        /// Linked to its project.
        let name: AttributedString
        /// What it does for Mamer; for a core, the consoles it runs.
        let purpose: String
        let makers: String
        let license: String

        init(name: String, purpose: String, credit: SoftwareCredit) {
            self.name = .link(name, to: credit.website)
            self.purpose = purpose
            makers = String(localized: "By \(credit.makers)")
            license = credit.licenseText
        }
    }

    struct Section: Equatable {
        let thanks: AttributedString
        let entries: [Entry]
    }

    let sections: [Section]

    init(
        systems: [LibretroSystem] = LibretroSystem.standard + LibretroSystem.optional,
        software: [BuiltInSoftware] = BuiltInSoftware.all,
        consoleNames: ConsoleNames
    ) {
        let libretro = AttributedString.link(Libretro.name, to: Libretro.website)
        let cores = LibretroSystem.cores(of: systems).map { core in
            Entry(
                name: core.displayName,
                purpose: systems.filter { $0.core == core }.map { consoleNames.name(of: $0.console) }.joined(separator: ", "),
                credit: core.credit
            )
        }
        sections = [
            Section(
                thanks: AttributedString(localized: "Mamer plays games with cores that other people make and share. Thank you to every one of them, and to \(libretro), which builds and hosts the cores."),
                entries: cores
            ),
            Section(
                thanks: AttributedString(localized: "Mamer itself is built on the work of others too. Thank you to:"),
                entries: software.map { Entry(name: $0.name, purpose: $0.purpose, credit: $0.credit) }
            ),
        ]
    }
}
