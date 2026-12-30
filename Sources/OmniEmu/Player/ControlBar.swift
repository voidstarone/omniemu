import AppKit
import PlayerControl

/// The bar of controls over the game: quit, pause, reset, save states, the
/// controls, the picture, the speedrun timer, films, the discs, a computer's
/// speed, performance and the volume.
@MainActor
final class ControlBar: NSVisualEffectView {
    private weak var player: PlayerControlling?
    private let keyNames: KeyNaming
    private let timerDisplays: TimerDisplays
    private let pauseButton = NSButton()
    private let filmButton = NSButton()
    private let volumeSlider = NSSlider()
    private weak var openMenu: NSMenu?

    init(player: PlayerControlling, keyNames: KeyNaming, timerDisplays: TimerDisplays) {
        self.timerDisplays = timerDisplays
        self.keyNames = keyNames
        self.player = player
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        buildLayout()
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows what the game does now; the menu bar changes it too.
    func refresh() {
        let isPaused = player?.isPaused ?? false
        set(pauseButton, symbol: isPaused ? "play.fill" : "pause.fill", label: isPaused ? String(localized: "Continue") : String(localized: "Pause"))
        if let isOn = player?.forwardsFilms {
            set(filmButton, symbol: "forward.fill", label: FilmItem.title)
            filmButton.contentTintColor = isOn ? .controlAccentColor : .labelColor
            filmButton.setAccessibilityValue(isOn)
        }
        volumeSlider.floatValue = player?.volume ?? 1
        openMenu?.update()
    }

    /// Clicks beside the buttons must not shoot in the game behind.
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}

    private func buildLayout() {
        volumeSlider.target = self
        volumeSlider.action = #selector(changeVolume(_:))
        volumeSlider.refusesFirstResponder = true
        volumeSlider.controlSize = .small
        volumeSlider.setAccessibilityLabel(String(localized: "Volume"))
        volumeSlider.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let speaker = NSImageView(image: NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil) ?? NSImage())
        speaker.contentTintColor = .secondaryLabelColor

        prepare(pauseButton, action: #selector(togglePause))
        prepare(filmButton, action: #selector(toggleFilms))
        filmButton.setAccessibilityRole(.checkBox)
        let films = player?.forwardsFilms == nil ? [] : [filmButton]
        let discs = player?.discs.isEmpty ?? true
            ? [] : [button("opticaldisc", String(localized: "Change Disc"), #selector(showDiscMenu(_:)))]
        let speed = player?.speed == nil
            ? [] : [button("gauge.with.dots.needle.50percent", String(localized: "Speed"), #selector(showSpeedMenu(_:)))]
        let screens = player?.screens == nil
            ? [] : [button("rectangle.on.rectangle", String(localized: "Screens"), #selector(showScreensMenu(_:)))]
        let performance = player?.performance == nil
            ? [] : [button("cpu", String(localized: "Performance"), #selector(showPerformanceMenu(_:)))]
        let row = NSStackView(views: [
            button("power", String(localized: "Quit Game"), #selector(quit)),
            pauseButton,
            button("arrow.counterclockwise", String(localized: "Reset"), #selector(showResetMenu(_:))),
            button("square.and.arrow.down.on.square", String(localized: "Save States"), #selector(showStatesMenu(_:))),
            button("gamecontroller", String(localized: "Controls"), #selector(showControlsMenu(_:))),
            button("tv", String(localized: "Picture"), #selector(showPictureMenu(_:))),
            button("stopwatch", String(localized: "Timer"), #selector(showTimerMenu(_:))),
        ] + films + discs + speed + screens + performance + [
            speaker,
            volumeSlider,
        ])
        row.spacing = 14
        row.edgeInsets = NSEdgeInsets(top: 10, left: 18, bottom: 10, right: 18)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func button(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        let button = NSButton()
        prepare(button, action: action)
        set(button, symbol: symbol, label: label)
        return button
    }

    private func prepare(_ button: NSButton, action: Selector) {
        button.target = self
        button.action = action
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .labelColor
        // The keyboard keeps playing the game.
        button.refusesFirstResponder = true
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
    }

    private func set(_ button: NSButton, symbol: String, label: String) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .medium))
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    // MARK: - Actions

    @objc private func quit() { player?.quit() }

    @objc private func togglePause() {
        player?.isPaused.toggle()
    }

    @objc private func toggleFilms() {
        if let player, let isOn = player.forwardsFilms { player.forwardsFilms = !isOn }
    }

    @objc private func changeVolume(_ slider: NSSlider) { player?.volume = slider.floatValue }

    // MARK: - Menus

    @objc private func showResetMenu(_ sender: NSButton) {
        if let player { open(ResetMenu(title: String(localized: "Reset"), player: player), above: sender) }
    }

    @objc private func showPictureMenu(_ sender: NSButton) {
        if let player { open(PictureMenu(player: player), above: sender) }
    }

    @objc private func showTimerMenu(_ sender: NSButton) {
        if let player { open(TimerMenu(player: player, displays: timerDisplays), above: sender) }
    }

    @objc private func showDiscMenu(_ sender: NSButton) {
        if let player { open(DiscMenu(player: player), above: sender) }
    }

    @objc private func showSpeedMenu(_ sender: NSButton) {
        if let player { open(SpeedMenu(player: player), above: sender) }
    }

    @objc private func showScreensMenu(_ sender: NSButton) {
        if let player { open(ScreensMenu(player: player), above: sender) }
    }

    @objc private func showPerformanceMenu(_ sender: NSButton) {
        if let player { open(PerformanceMenu(player: player), above: sender) }
    }

    @objc private func showControlsMenu(_ sender: NSButton) {
        if let player { open(ControlsMenu(player: player, keyNames: keyNames), above: sender) }
    }

    @objc private func showStatesMenu(_ sender: NSButton) {
        if let player { open(StatesMenu(player: player), above: sender) }
    }

    /// Returns once the menu has closed.
    private func open(_ menu: LiveMenu, above button: NSButton) {
        openMenu = menu
        menu.open(above: button)
        openMenu = nil
    }
}
