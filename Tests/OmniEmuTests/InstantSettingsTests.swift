import AppKit
import XCTest
@testable import OmniEmu

/// Edits in the real Preferences window reach the app as they are made.
@MainActor
final class InstantSettingsTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private var directory: URL!
    private let updates = FakeUpdates()
    private var applied: [AppConfig] = []
    private var controller: PreferencesWindowController!

    override func setUp() async throws {
        directory = fs.temporaryDirectory.appendingPathComponent("omniemu-\(UUID().uuidString)", isDirectory: true)
        try fs.createDirectory(at: directory, withIntermediateDirectories: true)
        var config = AppConfig(
            emulators: [], disabledEmulatorIDs: [], cabinetScreenIndex: 0, downloadArtwork: false,
            thumbnailSystems: [:], recoil: RecoilConfig(enabled: true), sindenBorder: nil,
            paths: AppPaths(supportDirectory: directory, cacheDirectory: directory),
            configDirectory: directory
        )
        controller = PreferencesWindowController(
            config: config, controlChoices: .standard,
            consoleNaming: ConsoleNaming(macRegion: .northAmerica),
            coinPricing: CoinPricing(locale: Locale(identifier: "en_US")),
            arcadeCoins: ArcadeCoinStoreImpl(paths: config.paths, fs: fs),
            metadataSources: MetadataAgentCatalog.standard(http: OfflineNetwork(), sources: .fake()).descriptors,
            metadataAccounts: MetadataAccountsImpl(agents: [], store: MemoryCredentialStore()),
            gunCalibration: GunCalibrationClient(
                poster: SilentCalibration(), launcher: NoCalibrationHelper(), closings: SilentCalibration(), app: FakeApp()
            ),
            application: ConfigSurroundings.fixture.application, fs: fs, links: RecordingLinks(), app: FakeApp(), updates: updates,
            onApply: { [unowned self] in applied.append($0) }, onSyncMedia: {}
        )
    }

    override func tearDown() async throws {
        controller.window?.close()
        controller = nil
        try fs.removeItem(at: directory)
    }

    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// Everything in one tab, on screen or not.
    private func tab(_ label: String) throws -> NSView {
        let content = try XCTUnwrap(controller.window?.contentView)
        let tabs = try XCTUnwrap(views(NSTabView.self, in: content).first)
        let item = try XCTUnwrap(tabs.tabViewItems.first { $0.label == label })
        tabs.selectTabViewItem(item)
        return try XCTUnwrap(item.view)
    }

    private func checkbox(_ title: String, in name: String = "Appearance") throws -> NSButton {
        try XCTUnwrap(views(NSButton.self, in: tab(name)).first { $0.title == title })
    }

    private func field(placeholder: String) throws -> NSTextField {
        try XCTUnwrap(views(NSTextField.self, in: tab("Features")).first { $0.placeholderString == placeholder })
    }

    private func type(_ text: String, into field: NSTextField) throws {
        XCTAssertTrue(controller.window?.makeFirstResponder(field) ?? false)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    func testCopyingEveryGameAppliesAndLocksThePlatforms() throws {
        try checkbox("Copy every game on a network drive to this Mac to play it", in: "Directories").performClick(nil)
        XCTAssertEqual(applied.last?.localGames, LocalGameSettings(copiesAll: true))
        let popup = try XCTUnwrap(views(NSPopUpButton.self, in: tab("Directories")).first)
        XCTAssertEqual(popup.numberOfItems, LocalGameRetention.allCases.count)
        popup.selectItem(at: 3)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(applied.last?.localGames, LocalGameSettings(copiesAll: true, retention: .upTo100GB))
    }

    func testACheckboxAppliesAndIsSavedAtOnce() throws {
        try checkbox("Show year under game titles").performClick(nil)

        XCTAssertEqual(applied.count, 1)
        let saved = try PropertyListDecoder.forConfig().decode(
            AppConfig.self, from: fs.readData(from: directory.appendingPathComponent("config.plist"))
        )
        XCTAssertEqual(saved.gameTileCaptions, applied[0].gameTileCaptions)
    }

    func testTheFeaturesTabCountsCoinsWithoutTheirPrice() async throws {
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        await ArcadeCoinStoreImpl(paths: paths, fs: fs).add(coins: 45)
        controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        let features = try tab("Features")
        func isShown() -> Bool { views(NSTextField.self, in: features).contains { $0.stringValue == "Coins inserted: 45" } }
        for _ in 0 ..< 200 where !isShown() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isShown())
    }

    func testTheDonationLinkIsBelowEveryTab() throws {
        let content = try XCTUnwrap(controller.window?.contentView)
        content.layoutSubtreeIfNeeded()
        let link = try XCTUnwrap(views(LinkButton.self, in: content).first)
        let tabs = try XCTUnwrap(views(NSTabView.self, in: content).first)
        XCTAssertFalse(link.isDescendant(of: tabs))
        XCTAssertLessThanOrEqual(link.convert(link.bounds, to: content).maxY, tabs.frame.minY)
        XCTAssertEqual(link.title, "Buy Me a Coffee")
    }

    func testNoTabMentionsCabinetModeWhileItIsOff() throws {
        let content = try XCTUnwrap(controller.window?.contentView)
        let tabs = try XCTUnwrap(views(NSTabView.self, in: content).first)
        for item in tabs.tabViewItems {
            let view = try tab(item.label)
            let texts = views(NSButton.self, in: view).map(\.title) + views(NSTextField.self, in: view).map(\.stringValue)
            XCTAssertFalse(texts.contains { $0.localizedCaseInsensitiveContains("cabinet mode") }, item.label)
        }
    }

    func testTheFeaturesTabMentionsGunsOnlyAlongWithThem() throws {
        let features = try tab("Features")
        func shown() -> [String] {
            (views(NSButton.self, in: features).map { ($0 as NSView, $0.title) }
                + views(NSTextField.self, in: features).map { ($0 as NSView, $0.stringValue) })
                .filter { !$0.0.isHiddenOrHasHiddenAncestor }.map(\.1)
        }
        func mentionsGuns() -> Bool {
            shown().contains { text in ["gun", "recoil", "sinden"].contains { text.localizedCaseInsensitiveContains($0) } }
        }
        func mentionsSinden() -> Bool { shown().contains { $0.localizedCaseInsensitiveContains("sinden") } }
        XCTAssertFalse(mentionsGuns())
        XCTAssertTrue(shown().contains("Arcade"))
        controller.offersSinden = true
        XCTAssertFalse(mentionsGuns(), "nothing without light guns")
        controller.offersLightGuns = true
        XCTAssertTrue(mentionsSinden())
        controller.offersSinden = false
        XCTAssertTrue(mentionsGuns())
        XCTAssertFalse(mentionsSinden(), "a feature of its own")
    }

    func testAnEditKeepsTheFeaturesOfTheConfig() throws {
        controller.currentConfig.features.set(.cabinetMode, isOn: true)
        try checkbox("Show year under game titles").performClick(nil)
        XCTAssertEqual(applied.last?.features.isOn(.cabinetMode), true)
    }

    func testTheCabinetTabComesAndGoesWithCabinetMode() throws {
        let content = try XCTUnwrap(controller.window?.contentView)
        let tabs = try XCTUnwrap(views(NSTabView.self, in: content).first)
        let without = tabs.tabViewItems.map(\.label)
        XCTAssertFalse(without.contains("Cabinet"))
        controller.offersCabinetMode = true
        let with = tabs.tabViewItems.map(\.label)
        XCTAssertEqual(with.firstIndex(of: "Cabinet"), with.firstIndex(of: "Metadata Sources").map { $0 + 1 })
        controller.offersCabinetMode = false
        XCTAssertEqual(tabs.tabViewItems.map(\.label), without)
    }

    func testLaunchingDirectlyIsOffUntilChosen() throws {
        let box = try checkbox("Launch games directly with a double-click")
        XCTAssertEqual(box.state, .off)
        box.performClick(nil)
        XCTAssertEqual(applied.last?.launchesGamesDirectly, true)
    }

    func testUncheckedFiltersAreHiddenAtOnce() throws {
        let decade = try checkbox("Decade")
        XCTAssertEqual(decade.state, .on)
        decade.performClick(nil)
        try checkbox("Favorites").performClick(nil)
        try checkbox("Show covers as 3D cases and boxes").performClick(nil)
        XCTAssertEqual(applied.last?.showsBoxesIn3D, false)
        XCTAssertEqual(applied.last?.hiddenSidebarFilterIDs, ["favorites", "decade"])
    }

    func testConsoleNamesOfAnotherRegionApplyAtOnce() throws {
        let popup = try XCTUnwrap(views(NSPopUpButton.self, in: tab("Appearance")).first {
            $0.itemTitles.contains("Japan") && $0.itemTitles.contains("Europe and Australia")
        })
        popup.selectItem(withTitle: "Japan")
        popup.sendAction(popup.action, to: popup.target)

        XCTAssertEqual(applied.last?.consoleNameRegion, .japan)
    }

    func testTheAppearanceStartsDarkAndAppliesAtOnce() throws {
        let control = try XCTUnwrap(views(NSSegmentedControl.self, in: tab("Appearance")).first)
        XCTAssertEqual((0 ..< control.segmentCount).map(control.label(forSegment:)), ["Light", "Dark", "Auto"])
        XCTAssertEqual(control.selectedSegment, 1)

        for (segment, mode) in [(0, AppearanceMode.light), (2, .automatic)] {
            control.selectedSegment = segment
            control.sendAction(control.action, to: control.target)
            XCTAssertEqual(applied.last?.appearanceMode, mode)
        }
        XCTAssertEqual(applied.count, 2)
        let saved = try PropertyListDecoder.forConfig().decode(
            AppConfig.self, from: fs.readData(from: directory.appendingPathComponent("config.plist"))
        )
        XCTAssertEqual(saved.appearanceMode, .automatic)
    }

    func testTextAppliesOnceItsFieldIsLeft() throws {
        try type("9000", into: field(placeholder: "8000"))
        XCTAssertEqual(applied.count, 0, "not for every key")

        controller.window?.makeFirstResponder(nil)
        XCTAssertEqual(applied.map { $0.recoil?.port }, [9000])

        try type("9000", into: field(placeholder: "8000"))
        controller.window?.makeFirstResponder(nil)
        XCTAssertEqual(applied.count, 1, "nothing changed")
    }

    func testClosingTheWindowAppliesTextStillBeingEdited() throws {
        try type("9001", into: field(placeholder: "8000"))
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(controller.windowShouldClose(window))
        XCTAssertEqual(applied.last?.recoil?.port, 9001)
    }

    func testAnUnusableValueHoldsBackOnlyItself() throws {
        // The first edit also writes out defaults (metadata sources).
        try checkbox("Show console under game titles").performClick(nil)
        applied = []

        try type("port", into: field(placeholder: "8000"))
        controller.window?.makeFirstResponder(nil)
        XCTAssertEqual(applied.count, 0)

        try checkbox("Pin system cursor when guns move", in: "Features").performClick(nil)
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(applied[0].recoil?.port, RecoilConfig().port)
    }

    func testAChangeMadeElsewhereIsNotUndone() throws {
        var outside = controller.currentConfig
        outside.sindenBorder = SindenBorderConfig(enabled: true)
        controller.configChangedElsewhere(outside)

        try checkbox("Show year under game titles").performClick(nil)
        XCTAssertEqual(applied.last?.sindenBorder?.enabled, true)
    }
}
