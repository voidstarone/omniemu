import XCTest
@testable import OmniEmu

final class GameGroupingTests: XCTestCase {
    private func disc(_ fileName: String, emulatorID: String = "duckstation", folder: String = "/roms/ps1", serial: String? = nil) -> GameDefinition {
        let name = (fileName as NSString).deletingPathExtension
        return GameDefinition(
            shortName: name,
            title: DiscNaming.prettify(name),
            year: nil,
            publisher: nil,
            systemKey: "\(emulatorID):psx",
            systemTitle: "PlayStation",
            emulatorID: emulatorID,
            mediaURL: URL(fileURLWithPath: "\(folder)/\(fileName)"),
            serial: serial,
            consoleKey: "psx",
            consoleTitle: "PlayStation"
        )
    }

    private func arcade(_ name: String, title: String, cloneOf: String? = nil) -> GameDefinition {
        GameDefinition(
            shortName: name,
            title: title,
            year: nil,
            publisher: nil,
            systemKey: "mame:model2",
            systemTitle: "Model2",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: "/roms/\(name).zip"),
            consoleKey: "arcade",
            consoleTitle: "Arcade",
            cloneOf: cloneOf
        )
    }

    // MARK: - Disc naming

    func testDiscNumberReadsEverySpelling() {
        XCTAssertEqual(DiscNaming.discNumber(in: "Final Fantasy VII (USA) (Disc 2).chd"), 2)
        XCTAssertEqual(DiscNaming.discNumber(in: "Metal Gear Solid disc 1.cue"), 1)
        XCTAssertEqual(DiscNaming.discNumber(in: "Metal Gear Solid [disc2of2][SLUS-00776]"), 2)
        XCTAssertEqual(DiscNaming.discNumber(in: "Game (Disc 3 of 4)"), 3)
        XCTAssertEqual(DiscNaming.discNumber(in: "Game CD2.iso"), 2)
        XCTAssertNil(DiscNaming.discNumber(in: "Point Blank (USA).chd"))
        XCTAssertNil(DiscNaming.discNumber(in: "Discworld (Europe).chd"))
    }

    func testRemovingDiscTagKeepsTheTitle() {
        XCTAssertEqual(DiscNaming.removingDiscTag("Final Fantasy VII (Disc 1)"), "Final Fantasy VII")
        XCTAssertEqual(DiscNaming.removingDiscTag("Metal Gear Solid Disc 1"), "Metal Gear Solid")
        XCTAssertEqual(DiscNaming.removingDiscTag("Discworld"), "Discworld")
    }

    func testNormalizedTitleIgnoresTagsArticlesAndPunctuation() {
        XCTAssertEqual(
            GameGrouping.normalizedTitle("Operative, The - No One Lives Forever (Europe) (En,fr,de,es,it)"),
            GameGrouping.normalizedTitle("The Operative - No One Lives Forever (Eu)")
        )
        XCTAssertNotEqual(
            GameGrouping.normalizedTitle("Time Crisis"),
            GameGrouping.normalizedTitle("Time Crisis - Project Titan")
        )
    }

    // MARK: - Grouping

    func testDiscsOfOneSetListOnceAsTheFirstDisc() {
        let games = [
            disc("Final Fantasy VII (USA) (Disc 2).chd"),
            disc("Final Fantasy VII (USA) (Disc 1).chd"),
            disc("Final Fantasy VII (USA) (Disc 3).chd"),
            disc("Tomb Raider (USA).chd"),
        ]

        let listed = GameGrouping.grouped(games)

        XCTAssertEqual(listed.map(\.title), ["Final Fantasy VII", "Tomb Raider"])
        let ff7 = listed[0]
        XCTAssertEqual(ff7.id, "duckstation:Final Fantasy VII (USA) (Disc 1)")
        XCTAssertEqual(ff7.mediaURL.lastPathComponent, "Final Fantasy VII (USA) (Disc 1).chd")
        XCTAssertEqual(ff7.mediaChoices.map(\.disc), [1, 2, 3])
        XCTAssertEqual(listed[1].media, [], "a single file carries no choices")
        XCTAssertEqual(listed[1].mediaChoices.count, 1)
    }

    func testCopiesOfOneGameListOnceWithEveryDiscAsAChoice() {
        let games = [
            disc("Metal Gear Solid (USA) (Disc 1).chd"),
            disc("Metal Gear Solid (USA) (Disc 2).chd"),
            disc("Metal Gear Solid disc 1.cue", folder: "/roms/ps1/Metal Gear Solid [disc1of2][SLUS-00594]", serial: "SLUS-00594"),
            disc("Metal Gear Solid disc 2.cue", folder: "/roms/ps1/Metal Gear Solid [disc2of2][SLUS-00776]", serial: "SLUS-00776"),
        ]

        let listed = GameGrouping.grouped(games)

        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual(listed[0].title, "Metal Gear Solid")
        XCTAssertEqual(listed[0].mediaChoices.count, 4)
        XCTAssertEqual(listed[0].ownMedia.disc, 1)
    }

    func testRegionCopiesListOnce() {
        let games = [
            disc("The Operative - No One Lives Forever (EU).chd", emulatorID: "pcsx2"),
            disc("Operative, The - No One Lives Forever (Europe) (En,Fr,De,Es,It).iso", emulatorID: "pcsx2"),
        ]

        XCTAssertEqual(GameGrouping.grouped(games).count, 1)
    }

    func testSameTitleOnDifferentBackendsStaysSeparate() {
        let games = [disc("Time Crisis (USA).chd"), disc("Time Crisis (USA).chd", emulatorID: "pcsx2")]

        XCTAssertEqual(GameGrouping.grouped(games).count, 2)
    }

    func testMAMEClonesFoldIntoTheirParent() {
        let games = [
            arcade("vcopa", title: "Virtua Cop (Revision A)", cloneOf: "vcop"),
            arcade("vcop", title: "Virtua Cop (Revision B)"),
            arcade("vcop2", title: "Virtua Cop 2"),
            arcade("doa", title: "Dead or Alive (Model 2B, Revision C)"),
        ]

        let listed = GameGrouping.grouped(games)

        XCTAssertEqual(listed.map(\.id), ["mame:vcop", "mame:vcop2", "mame:doa"])
        XCTAssertEqual(listed[0].mediaChoices.map(\.launchName), ["vcop", "vcopa"])
    }

    func testGroupingIsIdempotent() {
        let games = [
            disc("Chrono Cross (USA) (Disc 1).chd"),
            disc("Chrono Cross (USA) (Disc 2).chd"),
        ]
        let once = GameGrouping.grouped(games)

        XCTAssertEqual(GameGrouping.grouped(once), once)
        XCTAssertEqual(GameGrouping.grouped(once + [games[1]]), once)
    }

    // MARK: - Choosing what boots

    func testChosenCopyBootsWhileTheListingKeepsItsIdentity() throws {
        let listing = try XCTUnwrap(GameGrouping.grouped([
            arcade("vcop", title: "Virtua Cop (Revision B)"),
            arcade("vcopa", title: "Virtua Cop (Revision A)", cloneOf: "vcop"),
        ]).first)
        var overrides = GameInfoOverrides()
        overrides.mediaPath = "/roms/vcopa.zip"

        let booted = listing.applying(overrides)

        XCTAssertEqual(booted.id, "mame:vcop")
        XCTAssertEqual(booted.launchName, "vcopa")
        XCTAssertEqual(booted.mediaURL.path, "/roms/vcopa.zip")
        XCTAssertEqual(booted.defaultMediaURL.path, "/roms/vcop.zip")
    }

    func testChosenDiscBringsItsSerial() throws {
        let listing = try XCTUnwrap(GameGrouping.grouped([
            disc("MGS disc 1.cue", serial: "SLUS-00594"),
            disc("MGS disc 2.cue", serial: "SLUS-00776"),
        ]).first)
        var overrides = GameInfoOverrides()
        overrides.mediaPath = "/roms/ps1/MGS disc 2.cue"

        XCTAssertEqual(listing.applying(overrides).serial, "SLUS-00776")
    }

    func testStaleChoiceBootsTheDefault() throws {
        let listing = disc("Tomb Raider (USA).chd")
        var overrides = GameInfoOverrides()
        overrides.mediaPath = "/gone/Tomb Raider.iso"

        XCTAssertEqual(listing.applying(overrides).mediaURL, listing.mediaURL)
    }

    func testMediaMenuMarksTheDefaultAndSelectsTheChoice() throws {
        let listing = try XCTUnwrap(GameGrouping.grouped([
            disc("Chrono Cross (USA) (Disc 1).chd"),
            disc("Chrono Cross (USA) (Disc 2).chd"),
        ]).first)

        let menu = GameInfoMediaMenu(
            choices: listing.mediaChoices,
            defaultURL: listing.defaultMediaURL,
            selectedPath: "/roms/ps1/Chrono Cross (USA) (Disc 2).chd"
        )

        XCTAssertTrue(menu.isChoosable)
        XCTAssertNil(menu.options[0].path, "the default is stored as no override")
        XCTAssertTrue(menu.options[0].title.hasSuffix("(default)"))
        XCTAssertEqual(menu.selectedIndex, 1)
    }

    func testSingleFileHasNothingToChoose() {
        let game = disc("Tomb Raider (USA).chd")
        let menu = GameInfoMediaMenu(choices: game.mediaChoices, defaultURL: game.defaultMediaURL, selectedPath: nil)

        XCTAssertFalse(menu.isChoosable)
    }

    // MARK: - Arcade support files

    func testMAMEListsOnlyRunnableNonBiosMachines() {
        func machine(bios: Bool = false, runnable: Bool = true) -> MachineMetadata {
            MachineMetadata(
                name: "x", description: "X", year: nil, manufacturer: nil, sourceFile: nil,
                runnable: runnable, lightgun: false, isBios: bios, cloneOf: nil,
                category: nil, controls: [], buttons: 0, players: nil, coins: nil
            )
        }
        XCTAssertTrue(ArcadeSets.isPlayable(machine(), machinesKnown: true))
        XCTAssertFalse(ArcadeSets.isPlayable(machine(bios: true), machinesKnown: true))
        XCTAssertFalse(ArcadeSets.isPlayable(machine(runnable: false), machinesKnown: true))
        XCTAssertFalse(ArcadeSets.isPlayable(nil, machinesKnown: true), "device roms have no machine")
        XCTAssertTrue(ArcadeSets.isPlayable(nil, machinesKnown: false), "no machine list: keep every zip")
    }
}
