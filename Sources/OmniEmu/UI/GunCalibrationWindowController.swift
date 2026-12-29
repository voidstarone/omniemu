import AppKit
import os

/// Fullscreen aim fine-tuning: walks EACH gun through five targets inset
/// from the edges, samples the position reported at each trigger pull and
/// fits per-gun axis bounds (`GunAimFit`), handed back through `onFinish`.
/// The bounds go to MAME's IOHID lightgun provider as env vars and to the
/// OmniEmuGunHID driver (PCSX2, DuckStation...), correcting what the gun's
/// own calibration leaves behind. Targets stay inside the screen because
/// the gun's reading clips at its edges.
///
/// Two-gun flow: whichever gun fires first is "Gun A" through the first
/// pass of five targets; the other gun must fire through the second pass. No
/// crosshair is drawn — the target is a measurement marker and the raw gun
/// position would only mislead.
@MainActor
final class GunCalibrationWindowController: NSWindowController {
    private let cursors: MultiCursorController
    private let screenIndex: Int
    /// Slot (gun number) keyed per gun, resolved after both passes.
    private let onFinish: ([Int: GunCalibrationConfig]) -> Void
    /// Called when the user aborts with Esc (nothing saved).
    var onCancel: (() -> Void)?

    /// Targets in normalized coordinates (origin top-left). Each gun runs
    /// the whole sequence.
    private static let targets: [(name: String, x: Double, y: Double)] = [
        ("centre", 0.5, 0.5),
        (String(localized: "upper left"), 0.15, 0.15),
        (String(localized: "upper right"), 0.85, 0.15),
        (String(localized: "lower right"), 0.85, 0.85),
        (String(localized: "lower left"), 0.15, 0.85),
    ]

    private static let log = Logger(subsystem: "com.tlee.OmniEmu", category: "aim")
    private var step = 0
    /// Which gun fired each pass, and whether the result is already shown.
    private var progress = AimCalibrationProgress()
    /// Samples of both passes in shot order: indices 0...4 are gun A's
    /// five targets, 5...9 gun B's.
    private var samples: [(x: Double, y: Double)] = []
    /// Cursor that fired the first pass; the second pass ignores it so the
    /// other gun must fire.
    private var gunACursor: CursorState? { progress.gunA }
    private var pollTimer: Timer?
    private var escapeMonitor: Any?
    private var triggerToken: UUID?
    private var overlay: CalibrationOverlayView!
    private let app: AppActivating
    private let cursorVisibility: any CursorVisibility

    init(
        cursors: MultiCursorController,
        screenIndex: Int,
        app: AppActivating,
        cursorVisibility: any CursorVisibility,
        onFinish: @escaping ([Int: GunCalibrationConfig]) -> Void
    ) {
        self.app = app
        self.cursorVisibility = cursorVisibility
        self.cursors = cursors
        self.screenIndex = screenIndex
        self.onFinish = onFinish

        let screen = NSScreen.screens.indices.contains(screenIndex) ? NSScreen.screens[screenIndex] : (NSScreen.main ?? NSScreen.screens[0])
        let window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.level = .screenSaver
        window.backgroundColor = .black
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func start() {
        guard let window else { return }
        overlay = CalibrationOverlayView(frame: window.contentView?.bounds ?? .zero)
        overlay.autoresizingMask = [.width, .height]
        window.contentView = overlay
        window.makeKeyAndOrderFront(nil)
        app.activate()
        cursorVisibility.setHidden(true)
        // Presses from before the overlay opened (the click that launched
        // it) must not be consumed as calibration samples.
        cursors.clearArmedTriggers()
        triggerToken = cursors.addTriggerObserver { [weak self] cursor in
            self?.handleTrigger(cursor)
        }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.cancel()
                return nil
            }
            return event
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.cursors.pollTriggers() }
        }
        showTarget()
    }

    private func showTarget() {
        let target = Self.targets[step % Self.targets.count]
        overlay.target = NSPoint(x: target.x, y: target.y)
        // Player 1 (pink) runs the first pass, player 2 (blue) the
        // second; a lone gun runs its own pass. Banner, border and target
        // wear the player's colour for the whole pass.
        let player = expectedSlot() ?? 1
        overlay.banner = String(localized: "PLAYER \(player)")
        overlay.accent = Self.color(forPlayer: player)
        overlay.message = String(localized: "Player \(player): aim at the \(target.name) target and pull the trigger  (\(step % Self.targets.count + 1)/\(Self.targets.count))")
    }

    /// Time Crisis colours: player 1 pink, player 2 blue.
    static func color(forPlayer player: Int) -> NSColor {
        player == 2
            ? NSColor(srgbRed: 0.16, green: 0.55, blue: 1.0, alpha: 1)
            : NSColor(srgbRed: 1.0, green: 0.22, blue: 0.62, alpha: 1)
    }

    /// Slots of the attached guns, player 1 first.
    private func gunSlots() -> [Int] {
        Set(cursors.cursors.filter { $0.id != 0 }.compactMap { slot(for: $0) }).sorted()
    }

    /// Whose pass it is: the lowest slot first, then the other gun.
    private func expectedSlot() -> Int? {
        let slots = gunSlots()
        if step < Self.targets.count { return slots.first }
        guard let gunA = gunACursor, let slotA = slot(for: gunA) else { return slots.dropFirst().first }
        return slots.first { $0 != slotA }
    }

    private func handleTrigger(_ cursor: CursorState) {
        guard cursor.id != 0, !progress.finished else { return } // never the system mouse
        if let gunA = gunACursor {
            if step < Self.targets.count {
                // First pass belongs to the gun that started it; a stray
                // shot from the other gun must not be sampled.
                guard cursor.id == gunA.id else { return }
            } else {
                // Second pass: only the other gun counts.
                guard cursor.id != gunA.id else { return }
            }
        } else {
            // Player 1 starts; the other gun waits its turn.
            if let expected = expectedSlot(), slot(for: cursor) != expected { return }
        }
        if step >= Self.targets.count, let expected = expectedSlot(), slot(for: cursor) != expected { return }
        // The shot counts: remember which gun fired this pass.
        progress.recordShot(by: cursor, pass: step / Self.targets.count)
        samples.append((x: cursor.x, y: cursor.y))
        Self.log.notice("aim fine-tune shot \(self.step, privacy: .public) slot \(self.slot(for: cursor) ?? 0, privacy: .public) at \(Self.targets[self.step % Self.targets.count].name, privacy: .public): (\(cursor.x, privacy: .public), \(cursor.y, privacy: .public))")
        NSLog("OmniEmu aim calibration: step %d %@ id=%llu -> (%.4f, %.4f)",
              step, Self.targets[step % Self.targets.count].name, cursor.id, cursor.x, cursor.y)
        step += 1
        if step < Self.targets.count * 2 {
            // Pass 1 done: with only one gun attached there is no second
            // pass to run — finish with the samples collected. The user
            // can re-run calibration from Preferences when a second gun
            // is plugged in.
            if step == Self.targets.count, !hasSecondGun(besides: cursor) {
                finish()
            } else {
                showTarget()
            }
        } else {
            finish()
        }
    }

    /// True when a cursor other than the system mouse and the given one
    /// exists; the second calibration pass needs a second gun to fire.
    private func hasSecondGun(besides cursor: CursorState) -> Bool {
        cursors.cursors.contains { $0.id != 0 && $0.id != cursor.id }
    }

    /// Gun slot (1/2) for a cursor; see `GunSlot`.
    private func slot(for cursor: CursorState) -> Int? {
        GunSlot.slot(for: cursor)
    }

    private func finish() {
        guard let gunA = gunACursor else { return }
        let passA = Array(samples[0..<min(samples.count, Self.targets.count)])
        let configA: GunCalibrationConfig
        switch fit(passA, player: slot(for: gunA)) {
        case .success(let config):
            configA = config
        case .failure(let problem):
            redoPass(0, message: problem)
            return
        }
        if samples.count > Self.targets.count, let gunB = progress.gunB {
            guard let slotA = slot(for: gunA), let slotB = slot(for: gunB), slotA != slotB else {
                overlay.message = String(localized: "Gun slots could not be identified (gun names: \(gunA.name), \(gunB.name)). Press Esc to cancel.")
                return
            }
            let passB = Array(samples[Self.targets.count..<Self.targets.count * 2])
            switch fit(passB, player: slotB) {
            case .success(let configB):
                complete([slotA: configA, slotB: configB])
            case .failure(let problem):
                redoPass(1, message: problem)
            }
            return
        }
        // Single gun attached: calibrate it alone. Slot 2 stays
        // uncalibrated until the second gun is plugged in and
        // calibration runs again.
        guard let slotA = slot(for: gunA) else {
            overlay.message = String(localized: "Gun slot could not be identified (gun name: \(gunA.name)). Press Esc to cancel.")
            return
        }
        complete([slotA: configA])
    }

    /// Shows the result for a moment, then hands it back.
    private func complete(_ result: [Int: GunCalibrationConfig]) {
        for (slot, config) in result.sorted(by: { $0.key < $1.key }) {
            Self.log.notice("aim fine-tune saved slot \(slot, privacy: .public): x \(config.xMin, privacy: .public)...\(config.xMax, privacy: .public) y \(config.yMin, privacy: .public)...\(config.yMax, privacy: .public)")
        }
        progress.markFinished()
        overlay.banner = String(localized: "SAVED")
        overlay.accent = .systemGreen
        let players = result.keys.sorted().map { String(localized: "player \($0)") }.formatted(.list(type: .and))
        overlay.message = String(localized: "Aim corrected for \(players).")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.tearDown()
            self.cursorVisibility.setHidden(false)
            self.onFinish(result)
        }
    }

    /// Fits one pass; the failure is a message for the player.
    private func fit(_ passSamples: [(x: Double, y: Double)], player: Int?) -> Result<GunCalibrationConfig, PassProblem> {
        let name = player.map { String(localized: "Player \($0)") } ?? String(localized: "This gun")
        let shots = zip(Self.targets, passSamples).map { target, sample in
            GunAimFit.Shot(targetX: target.x, targetY: target.y, rawX: sample.x, rawY: sample.y)
        }
        switch GunAimFit.fit(shots) {
        case .success(let config):
            return .success(config)
        case .failure(let failure):
            Self.log.error("aim fine-tune rejected for \(name, privacy: .public): \(String(describing: failure), privacy: .public) samples \(String(describing: passSamples), privacy: .public)")
            switch failure {
            case .inconsistent(let worst, let shot):
                return .failure(PassProblem(text: String(localized: "\(name): the \(Self.targets[shot].name) shot missed by \(Int((worst * 100).rounded()))% of the screen — shoot your five targets again.")))
            case .notTracking:
                return .failure(PassProblem(text: failureMessage(for: passSamples)))
            case .tooFewShots:
                return .failure(PassProblem(text: String(localized: "\(name): not enough shots — shoot your five targets again.")))
            }
        }
    }

    struct PassProblem: Error {
        let text: String
    }

    /// Repeats one player's pass; the other player's shots are kept.
    private func redoPass(_ pass: Int, message: PassProblem) {
        step = pass * Self.targets.count
        samples = Array(samples.prefix(step))
        progress.restart(fromPass: pass)
        if pass == 0 {
            samples.removeAll()
        }
        showTarget()
        overlay.message = "\(message.text)   \(overlay.message)"
    }

    /// What to tell the user when a pass's samples do not track at all. All
    /// samples landing on the same point means the cursor's axes are frozen
    /// (a stale dext generation holding the gun reports buttons but not
    /// fresh positions) — replugging is the remedy, not re-aiming.
    private func failureMessage(for passSamples: [(x: Double, y: Double)]) -> String {
        let xs = passSamples.map(\.x)
        let ys = passSamples.map(\.y)
        if let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
           maxX - minX < 0.005, maxY - minY < 0.005 {
            return String(localized: "Gun position is not tracking (frozen axes) — unplug both guns, plug them back in, then try again.")
        }
        return String(localized: "The shots did not follow the targets — shoot your five targets again.")
    }

    private func cancel() {
        // Esc during the "SAVED" banner must not cancel a run whose result
        // is about to be handed to onFinish.
        guard progress.canCancel else { return }
        tearDown()
        cursorVisibility.setHidden(false)
        onCancel?()
    }

    private func tearDown() {
        pollTimer?.invalidate()
        pollTimer = nil
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        if let triggerToken {
            cursors.removeTriggerObserver(triggerToken)
            self.triggerToken = nil
        }
        window?.orderOut(nil)
    }
}

/// Draws the current target, the step message, and an optional huge player
/// banner that marks each gun pass until its first shot.
@MainActor
final class CalibrationOverlayView: NSView {
    var target: NSPoint = .zero {
        didSet { needsDisplay = true }
    }

    var message: String = "" {
        didSet { needsDisplay = true }
    }

    var banner: String? {
        didSet { needsDisplay = true }
    }

    /// The current player's colour.
    var accent: NSColor = .systemYellow {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()

        accent.setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 10, dy: 10))
        border.lineWidth = 20
        border.stroke()

        if let banner {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 120, weight: .heavy),
                .foregroundColor: accent,
            ]
            let text = banner as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(
                at: NSPoint(x: (bounds.width - size.width) / 2, y: bounds.height * 0.62),
                withAttributes: attrs
            )
        }

        let center = NSPoint(x: target.x * bounds.width, y: (1 - target.y) * bounds.height)
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - 28, y: center.y - 28, width: 56, height: 56))
        ring.lineWidth = 3
        accent.setStroke()
        ring.stroke()
        let dot = NSBezierPath(ovalIn: NSRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
        accent.setFill()
        dot.fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let text = message as NSString
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: bounds.height * 0.12), withAttributes: attrs)
    }
}
