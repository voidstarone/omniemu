import AppKit
import PlayerControl

/// Shows how a run stands.
@MainActor
protocol RunStatusShowing: AnyObject {
    func show(_ timer: RunTimer)
    /// Nil while the time goes on.
    func show(waitingFor hold: RunHold?)
}

/// A sign for what the timer waits for, the speedrun timer and any controls,
/// from left to right. Clicks and shots beside the controls go to what is below
/// it.
@MainActor
class RunStatusView: FilledView, RunStatusShowing {
    private let sign = NSImageView()
    private let time = NSTextField(labelWithString: "")
    private let controls: [NSView]
    private var timer = RunTimer()
    private var hold: RunHold?

    init(fontSize: CGFloat, background: NSColor, margin: CGFloat, controls: [NSView] = []) {
        self.controls = controls
        super.init(frame: .zero)
        fill = background
        time.font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        time.setAccessibilityLabel(String(localized: "Speedrun timer"))
        sign.symbolConfiguration = .init(pointSize: fontSize * 0.8, weight: .semibold)
        sign.contentTintColor = .secondaryLabelColor
        let row = NSStackView(views: [sign, time] + controls)
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: margin),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
        ])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ timer: RunTimer) {
        self.timer = timer
        refresh()
    }

    func show(waitingFor hold: RunHold?) {
        self.hold = hold
        refresh()
    }

    /// Dimmed whenever the time stands still.
    private func refresh() {
        time.stringValue = timer.text
        time.textColor = timer.isRunning && hold == nil ? .labelColor : .secondaryLabelColor
        sign.isHidden = hold == nil
        sign.image = hold.flatMap { NSImage(systemSymbolName: $0.sign.symbol, accessibilityDescription: $0.sign.description) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return controls.first { !$0.isHidden && $0.bounds.contains($0.convert(point, from: superview)) }
    }
}

/// The strip along the bottom of a game's window, with buttons that start,
/// stop and reset the timer. For a game on several discs it also has the button to
/// change them.
final class StatusBar: RunStatusView {
    static let height: CGFloat = 26

    private weak var player: PlayerControlling?
    private let discButton = NSButton()
    private let timerButton = NSButton()
    private let resetButton = NSButton()
    private var timerButtonStops = false

    init(player: PlayerControlling?) {
        self.player = player
        super.init(fontSize: 14, background: LibraryColors.statusBar, margin: 12, controls: [timerButton, resetButton])
        discButton.image = NSImage(systemSymbolName: "opticaldisc", accessibilityDescription: nil)
        discButton.imagePosition = .imageLeading
        discButton.font = .systemFont(ofSize: 12, weight: .medium)
        discButton.toolTip = String(localized: "Change Disc")
        configure(discButton, action: #selector(showDiscs))
        timerButton.imagePosition = .imageOnly
        configure(timerButton, action: #selector(toggleTimer))
        resetButton.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: RunTimer.resetTitle)
        resetButton.imagePosition = .imageOnly
        resetButton.toolTip = RunTimer.resetTitle
        configure(resetButton, action: #selector(resetTimer))
        discButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(discButton)
        NSLayoutConstraint.activate([
            discButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            discButton.topAnchor.constraint(equalTo: topAnchor),
            discButton.bottomAnchor.constraint(equalTo: bottomAnchor),
        ] + [timerButton, resetButton].flatMap {
            // The whole height is easier to hit than the symbol.
            [$0.widthAnchor.constraint(equalToConstant: Self.height), $0.heightAnchor.constraint(equalToConstant: Self.height)]
        })
        showDisc()
        showTimerButton(for: RunTimer())
        resetButton.isEnabled = false
    }

    private func configure(_ button: NSButton, action: Selector) {
        button.isBordered = false
        button.contentTintColor = .labelColor
        // The keyboard keeps playing the game.
        button.refusesFirstResponder = true
        button.target = self
        button.action = action
    }

    override func show(_ timer: RunTimer) {
        super.show(timer)
        // Comes with every picture, while the buttons seldom change.
        if resetButton.isEnabled == timer.isAtZero { resetButton.isEnabled = !timer.isAtZero }
        if timer.isRunning != timerButtonStops { showTimerButton(for: timer) }
    }

    private func showTimerButton(for timer: RunTimer) {
        timerButtonStops = timer.isRunning
        timerButton.image = NSImage(
            systemSymbolName: timer.isRunning ? "stop.fill" : "play.fill", accessibilityDescription: timer.toggleTitle
        )
        timerButton.toolTip = timer.toggleTitle
    }

    @objc private func toggleTimer() {
        player?.runTimer(!timerButtonStops)
    }

    @objc private func resetTimer() {
        player?.resetRunTimer()
    }

    func showDisc() {
        discButton.isHidden = player?.discs.isEmpty ?? true
        if let disc = player?.disc { discButton.title = DiscMenu.title(of: disc) }
    }

    @objc private func showDiscs() {
        if let player { DiscMenu(player: player).open(above: discButton) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHidden && !discButton.isHidden && discButton.frame.contains(convert(point, from: superview))
            ? discButton : super.hitTest(point)
    }
}

/// In a corner of the picture, as wide as what it shows. Always dark, as it
/// stands on the game.
final class TimerOverlay: RunStatusView {
    static let height: CGFloat = 40

    init() {
        super.init(fontSize: 24, background: NSColor(white: 0, alpha: 0.55), margin: 12)
        appearance = NSAppearance(named: .darkAqua)
        cornerRadius = 8
    }
}
