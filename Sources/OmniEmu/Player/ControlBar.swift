import AppKit
import PlayerControl

/// The bar of controls over the game: quit, pause, reset, save states, the
/// controls, the picture, a computer's speed and the volume.
@MainActor
final class ControlBar: NSVisualEffectView {
    private weak var player: PlayerControlling?
    private let keyNames: KeyNaming
    private let pauseButton = NSButton()
    private let volumeSlider = NSSlider()
    private weak var openMenu: NSMenu?

    init(player: PlayerControlling, keyNames: KeyNaming) {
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
        let speed = player?.speed == nil
            ? [] : [button("gauge.with.dots.needle.50percent", String(localized: "Speed"), #selector(showSpeedMenu(_:)))]
        let row = NSStackView(views: [
            button("power", String(localized: "Quit Game"), #selector(quit)),
            pauseButton,
            button("arrow.counterclockwise", String(localized: "Reset"), #selector(showResetMenu(_:))),
            button("square.and.arrow.down.on.square", String(localized: "Save States"), #selector(showStatesMenu(_:))),
            button("gamecontroller", String(localized: "Controls"), #selector(showControlsMenu(_:))),
            button("tv", String(localized: "Picture"), #selector(showPictureMenu(_:))),
        ] + speed + [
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

    @objc private func changeVolume(_ slider: NSSlider) { player?.volume = slider.floatValue }

    // MARK: - Menus

    @objc private func showResetMenu(_ sender: NSButton) {
        if let player { open(ResetMenu(title: String(localized: "Reset"), player: player), above: sender) }
    }

    @objc private func showPictureMenu(_ sender: NSButton) {
        if let player { open(PictureMenu(player: player), above: sender) }
    }

    @objc private func showSpeedMenu(_ sender: NSButton) {
        if let player { open(SpeedMenu(player: player), above: sender) }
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
        player?.isHeld = true
        menu.appearance = appearance
        // Filled now, because its place depends on its height.
        menu.refill()
        let top = NSPoint(x: 0, y: button.isFlipped ? -menu.size.height - 12 : button.bounds.height + menu.size.height + 12)
        menu.popUp(positioning: nil, at: top, in: button)
        openMenu = nil
        player?.isHeld = false
    }
}
