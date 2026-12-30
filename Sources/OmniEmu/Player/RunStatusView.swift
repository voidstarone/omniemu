import AppKit
import PlayerControl

/// Shows how a run stands.
@MainActor
protocol RunStatusShowing: AnyObject {
    func show(_ timer: RunTimer)
    /// Nil while the time goes on.
    func show(waitingFor hold: RunHold?)
}

/// A sign for what the timer waits for, and the speedrun timer, from left to
/// right. It only shows; clicks and shots go to what is below it.
@MainActor
class RunStatusView: NSView, RunStatusShowing {
    private let sign = NSImageView()
    private let time = NSTextField(labelWithString: "")
    private var timer = RunTimer()
    private var hold: RunHold?

    init(fontSize: CGFloat, background: NSColor, margin: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = background.cgColor
        appearance = NSAppearance(named: .darkAqua)
        time.font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        time.setAccessibilityLabel(String(localized: "Speedrun timer"))
        sign.symbolConfiguration = .init(pointSize: fontSize * 0.8, weight: .semibold)
        sign.contentTintColor = .secondaryLabelColor
        let row = NSStackView(views: [sign, time])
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

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The strip along the bottom of a game's window. For a game on several discs
/// it also has the button to change them.
final class StatusBar: RunStatusView {
    static let height: CGFloat = 26

    private weak var player: PlayerControlling?
    private let discButton = NSButton()

    init(player: PlayerControlling?) {
        self.player = player
        super.init(fontSize: 14, background: NSColor(white: 0.11, alpha: 1), margin: 12)
        discButton.image = NSImage(systemSymbolName: "opticaldisc", accessibilityDescription: nil)
        discButton.imagePosition = .imageLeading
        discButton.isBordered = false
        discButton.font = .systemFont(ofSize: 12, weight: .medium)
        discButton.contentTintColor = .labelColor
        discButton.toolTip = String(localized: "Change Disc")
        // The keyboard keeps playing the game.
        discButton.refusesFirstResponder = true
        discButton.target = self
        discButton.action = #selector(showDiscs)
        discButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(discButton)
        NSLayoutConstraint.activate([
            discButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            discButton.topAnchor.constraint(equalTo: topAnchor),
            discButton.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        showDisc()
    }

    func showDisc() {
        discButton.isHidden = player?.discs.isEmpty ?? true
        if let disc = player?.disc { discButton.title = DiscMenu.title(of: disc) }
    }

    @objc private func showDiscs() {
        if let player { DiscMenu(player: player).open(above: discButton) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHidden && !discButton.isHidden && discButton.frame.contains(convert(point, from: superview)) ? discButton : nil
    }
}

/// In a corner of the picture, as wide as what it shows.
final class TimerOverlay: RunStatusView {
    static let height: CGFloat = 40

    init() {
        super.init(fontSize: 24, background: NSColor(white: 0, alpha: 0.55), margin: 12)
        layer?.cornerRadius = 8
    }
}
