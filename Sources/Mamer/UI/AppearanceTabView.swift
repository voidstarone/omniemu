import AppKit

/// The window controller's concern the Appearance tab delegates upward.
@MainActor
protocol AppearanceTabViewDelegate: AnyObject {
    func appearanceTabChanged()
}

/// Appearance tab: how the library shows its games, and what a click on one
/// does.
@MainActor
final class AppearanceTabView: NSView {
    weak var delegate: AppearanceTabViewDelegate?

    private static let modes = AppearanceMode.allCases

    private let modeControl = NSSegmentedControl(
        labels: modes.map(\.title), trackingMode: .selectOne, target: nil, action: nil
    )
    private let launchDirectlyButton = NSButton()
    private let boxesButton = NSButton()
    private let consoleNamesPopUp = NSPopUpButton()
    private let showConsoleButton = NSButton()
    private let showYearButton = NSButton()
    private let filterButtons = SidebarFilter.allCases.map { (filter: $0, button: NSButton()) }

    /// - Parameter macRegion: whose console names the Mac's own region means.
    init(macRegion: ConsoleNameRegion) {
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        configure(launchDirectlyButton, title: String(localized: "Launch games directly with a double-click"))
        launchDirectlyButton.toolTip = String(localized: "When this is off, clicking a game opens its page with details and the Play button.")
        configure(boxesButton, title: String(localized: "Show covers as 3D cases and boxes"))
        configure(showConsoleButton, title: String(localized: "Show console under game titles"))
        configure(showYearButton, title: String(localized: "Show year under game titles"))
        for (filter, button) in filterButtons { configure(button, title: filter.title) }
        configureConsoleNames(macRegion: macRegion)
        configureModes()

        let stack = PrefsLayout.column(spacing: 10)
        let boxesNote = PrefsLayout.hintLabel(String(localized: "Home and the game pages show each cover in its console's packaging. Drag the cover on a game's page to turn it, or click it to enlarge it. Scans of the back and spine come from the LaunchBox Games Database and are downloaded the first time."))
        let filters = PrefsLayout.column(spacing: 6)
        filterButtons.forEach { filters.addArrangedSubview($0.button) }
        for view in [
            PrefsLayout.labeledRow(String(localized: "Appearance"), controls: [modeControl, NSView()]),
            PrefsLayout.sectionLabel(String(localized: "Library")),
            launchDirectlyButton,
            PrefsLayout.labeledRow(String(localized: "Console names"), controls: [consoleNamesPopUp]),
            showConsoleButton,
            showYearButton,
            PrefsLayout.sectionLabel(String(localized: "Covers")),
            boxesButton,
            boxesNote,
            PrefsLayout.sectionLabel(String(localized: "Filters to show")),
            filters,
        ] {
            PrefsLayout.addFullWidth(view, to: stack)
        }
        PrefsLayout.pin(stack, to: self, inset: 16)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func configureModes() {
        modeControl.target = self
        modeControl.action = #selector(changed(_:))
        modeControl.toolTip = String(localized: "Auto is light or dark along with macOS.")
        modeControl.setAccessibilityLabel(String(localized: "Appearance"))
    }

    /// The Mac's region first, then every market with names of its own.
    private func configureConsoleNames(macRegion: ConsoleNameRegion) {
        let choices: [(String, ConsoleNameRegion?)] = [(String(localized: "Same as this Mac (\(macRegion.title))"), nil)]
            + ConsoleNameRegion.allCases.map { ($0.title, $0) }
        for (title, region) in choices {
            // Added to the menu directly, which allows two alike.
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = region
            consoleNamesPopUp.menu?.addItem(item)
        }
        consoleNamesPopUp.menu?.insertItem(.separator(), at: 1)
        consoleNamesPopUp.target = self
        consoleNamesPopUp.action = #selector(changed(_:))
        consoleNamesPopUp.toolTip = String(localized: "Some consoles were sold under other names elsewhere: the Genesis is the Mega Drive in Europe and Japan, and the NES is the Famicom in Japan.")
        consoleNamesPopUp.setAccessibilityLabel(String(localized: "Console names"))
    }

    private func configure(_ button: NSButton, title: String) {
        button.setButtonType(.switch)
        button.title = title
        button.alignment = .left
        button.target = self
        button.action = #selector(changed(_:))
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    @objc private func changed(_ sender: NSControl) {
        delegate?.appearanceTabChanged()
    }

    func load(config: AppConfig) {
        modeControl.selectedSegment = Self.modes.firstIndex(of: config.appearanceMode) ?? -1
        launchDirectlyButton.state = config.launchesGamesDirectly ? .on : .off
        boxesButton.state = config.showsBoxesIn3D ? .on : .off
        let names = consoleNamesPopUp.itemArray.firstIndex {
            !$0.isSeparatorItem && $0.representedObject as? ConsoleNameRegion == config.consoleNameRegion
        }
        consoleNamesPopUp.selectItem(at: names ?? 0)
        showConsoleButton.state = config.gameTileCaptions.showConsole ? .on : .off
        showYearButton.state = config.gameTileCaptions.showYear ? .on : .off
        let hiddenFilters = SidebarFilter.set(ids: config.hiddenSidebarFilterIDs)
        for (filter, button) in filterButtons { button.state = hiddenFilters.contains(filter) ? .off : .on }
    }

    var draft: AppearanceDraft {
        AppearanceDraft(
            appearanceMode: Self.modes.indices.contains(modeControl.selectedSegment) ? Self.modes[modeControl.selectedSegment] : .dark,
            gameTileCaptions: GameTileCaptions(showConsole: showConsoleButton.state == .on, showYear: showYearButton.state == .on),
            launchesGamesDirectly: launchDirectlyButton.state == .on,
            showsBoxesIn3D: boxesButton.state == .on,
            hiddenSidebarFilterIDs: filterButtons.filter { $0.button.state == .off }.map(\.filter.rawValue),
            consoleNameRegion: consoleNamesPopUp.selectedItem?.representedObject as? ConsoleNameRegion
        )
    }
}
