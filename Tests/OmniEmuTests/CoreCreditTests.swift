import AppKit
import XCTest
@testable import OmniEmu

@MainActor
final class CoreCreditTests: XCTestCase {
    private let cores = LibretroSystem.cores(of: LibretroSystem.all)

    private func links(in text: AttributedString) -> [String: String] {
        Dictionary(uniqueKeysWithValues: text.runs.compactMap { run in
            run.link.map { (String(text[run.range].characters), $0.absoluteString) }
        })
    }

    func testEveryCoreNamesItsMakersLicenseAndPage() {
        for core in cores {
            XCTAssertFalse(core.credit.authors.isEmpty, core.name)
            XCTAssertFalse(core.credit.license.isEmpty, core.name)
            XCTAssertEqual(URL(string: core.credit.website)?.scheme, "https", core.name)
        }
    }

    func testThanksLinkTheCoreAndLibretro() {
        let thanks = LibretroCoreID.pcee2.credit.thanks(for: "PCEE2")
        XCTAssertEqual(
            String(thanks.characters),
            "Thanks to PCSX2 Team and WizzardSK for making PCEE2, and to libretro for building and hosting it. License: GPLv3"
        )
        XCTAssertEqual(links(in: thanks), ["PCEE2": LibretroCoreID.pcee2.credit.website, "libretro": Libretro.website])
    }

    func testACoreNobodyHostsThanksItsMakersOnly() {
        let core = LibretroCoreID.cemu
        let thanks = core.credit.thanks(for: core.displayName, from: nil)
        XCTAssertEqual(
            String(thanks.characters), "Thanks to Team Cemu for making Cemu. License: MPL-2.0"
        )
        XCTAssertEqual(links(in: thanks), ["Cemu": core.credit.website])
    }

    func testAboutCreditsEveryCoreOnceWithItsConsoles() throws {
        let credits = AboutCredits(consoleNames: .standard)
        XCTAssertEqual(credits.sections[1].entries.map { String($0.name.characters) }, cores.map(\.displayName))
        let dolphin = try XCTUnwrap(credits.sections[1].entries.first { String($0.name.characters) == "Dolphin" })
        XCTAssertEqual(dolphin.purpose, "GameCube, Wii")
        XCTAssertEqual(dolphin.makers, "By Team Dolphin")

        let text = AboutPanelPresenterImpl.text(of: credits)
        var linked: Set<String> = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            (value as? URL).map { _ = linked.insert($0.absoluteString) }
        }
        let all = cores.map(\.credit) + BuiltInSoftware.all.map(\.credit)
        XCTAssertEqual(linked, Set(all.map(\.website) + all.compactMap(\.licensePage) + [Libretro.website, OmniEmuLicense.page]))
    }

    func testAboutHasADonationLinkBelowTheCredits() throws {
        let links = RecordingLinks()
        let about = AboutPanelPresenterImpl(
            identity: AppIdentity(infoDictionary: ["CFBundleName": "OmniEmu"], icon: nil), links: links
        )
        let content = about.content(for: AboutCredits(consoleNames: .standard))
        let link = try XCTUnwrap(content.subviews.compactMap { $0 as? LinkButton }.first, "outside the text that scrolls")
        content.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first)
        XCTAssertGreaterThan(scroll.frame.height, 200)
        XCTAssertLessThanOrEqual(link.frame.maxY, scroll.frame.minY)
        XCTAssertGreaterThanOrEqual(link.frame.minY, 0)
        link.performClick(nil)
        XCTAssertEqual(links.opened, [DonationPage.url])
    }

    func testAboutTellsOmniEmusOwnLicense() {
        let own = AboutCredits(consoleNames: .standard).sections[0]
        XCTAssertTrue(String(own.thanks.characters).contains("no warranty"))
        XCTAssertEqual(links(in: own.thanks), [OmniEmuLicense.name: OmniEmuLicense.page])
        XCTAssertNotNil(Bundle.main.url(forResource: "LICENSE", withExtension: nil))
        XCTAssertNotNil(Bundle.main.url(forResource: "NOTICE", withExtension: "md"))
    }

    func testAboutCreditsWhatOmniEmuIsBuiltOn() {
        let software = AboutCredits(consoleNames: .standard).sections[2].entries
        XCTAssertEqual(software.map { String($0.name.characters) }, ["CRT Hyllian", "MoltenVK", "Namco Arcade Gun", "OpenEmu", "Sparkle"])
        XCTAssertEqual(software.map(\.makers), ["By Hyllian", "By The Brenwill Workshop Ltd. and Khronos Group", "By Martoscar", "By OpenEmu Team", "By Sparkle Project"])
        XCTAssertEqual(
            software.map { String($0.license.characters) },
            ["License: MIT", "License: Apache-2.0", "License: CC BY 4.0", "License: BSD-3-Clause", "License: MIT"]
        )
    }

    /// CC BY asks for the maker, the work, the license with a link, and what was changed.
    func testAboutCreditsTheGunModelAsItsLicenseAsks() throws {
        let gun = try XCTUnwrap(AboutCredits(consoleNames: .standard).sections[2].entries.first { $0.makers == "By Martoscar" })
        XCTAssertEqual(
            links(in: gun.name),
            ["Namco Arcade Gun": "https://sketchfab.com/3d-models/namco-arcade-gun-15fbd5b9add94a34b5c21746e3dd32be"]
        )
        XCTAssertEqual(links(in: gun.license), ["License: CC BY 4.0": "https://creativecommons.org/licenses/by/4.0/"])
        XCTAssertTrue(gun.purpose.contains("converted from the original"))
    }

    func testSetupNamesTheMakersBesideEachCore() throws {
        let choices = SetupChoices(
            detect: { [EmulatorConfig(id: BackendID.libretro, displayName: "OmniEmu", executable: "/player")] },
            installers: EmulatorInstallerCatalog(all: []), cores: FakeSetupCores()
        )
        let rows = choices.groups.flatMap(\.rows)
        let psx = try XCTUnwrap(rows.first { $0.id == .core("mednafen_psx_hw") })
        XCTAssertEqual(psx.credit, "By Mednafen Team")
        XCTAssertTrue(try XCTUnwrap(psx.toolTip).contains("BIOS"))
        XCTAssertTrue(try XCTUnwrap(psx.toolTip).contains("Thanks to Mednafen Team"))
        XCTAssertTrue(rows.allSatisfy { if case .core = $0.id { $0.credit != nil } else { $0.credit == nil } })
    }
}
