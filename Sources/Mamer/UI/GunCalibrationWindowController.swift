import AppKit

/// Fullscreen aim-calibration overlay: walks EACH gun through four screen
/// edges, samples the position reported at each trigger pull, and hands the
/// resulting per-slot on-screen axis bounds back through `onFinish`. The
/// bounds become `GunCalibrationConfig` values, passed to MAME's IOHID
/// lightgun provider as env vars so gun aim covers the screen edge to edge.
///
/// The gun camera's field of view is taller than a 16:9 screen, so its raw
/// Y values never reach the top/bottom of the virtual range; MAME maps the
/// raw range to the screen directly and needs the real on-screen bounds.
///
/// Two-gun flow: whichever gun fires first is "Gun A" through the first
/// four targets; the other gun must fire through the second pass. No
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

    /// Edge targets in normalized coordinates (origin top-left). Order:
    /// left, right, top, bottom. Each gun runs the whole sequence.
    private static let targets: [(name: String, x: Double, y: Double)] = [
        ("left edge", 0.03, 0.5),
        ("right edge", 0.97, 0.5),
        ("top edge", 0.5, 0.03),
        ("bottom edge", 0.5, 0.97),
    ]

    private var step = 0
    /// Samples of the current pass (0...3 gun A, 4...7 gun B).
    private var samples: [(x: Double, y: Double)] = []
    /// Cursor that fired the first pass; the second pass ignores it so the
    /// other gun must fire.
    private var gunACursor: CursorState?
    private var pollTimer: Timer?
    private var escapeMonitor: Any?
    private var triggerToken: UUID?
    private var overlay: CalibrationOverlayView!

    init(cursors: MultiCursorController, screenIndex: Int, onFinish: @escaping ([Int: GunCalibrationConfig]) -> Void) {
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
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.hide()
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
        let passNumber = step / Self.targets.count + 1
        let gunName = gunACursor == nil ? "either gun" : "the other gun"
        overlay.message = "Gun pass \(passNumber): aim \(gunName) at the \(target.name) target and pull the trigger  (\(step % Self.targets.count + 1)/\(Self.targets.count))"
        // A big player banner marks each pass and stays until that pass's
        // first shot, so player 1 cannot accidentally run both passes.
        if step == 0 {
            overlay.banner = "PLAYER 1"
        } else if step == Self.targets.count {
            overlay.banner = "PLAYER 2"
        }
    }

    private func handleTrigger(_ cursor: CursorState) {
        guard cursor.id != 0 else { return } // never the system mouse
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
            gunACursor = cursor
        }
        // The pass's first shot dismisses its player banner.
        if step == 0 || step == Self.targets.count {
            overlay.banner = nil
        }
        samples.append((x: cursor.x, y: cursor.y))
        NSLog("Mamer aim calibration: step %d %@ id=%llu -> (%.4f, %.4f)",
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

    /// Gun slot (1/2) for a cursor: the player switch when classified,
    /// otherwise the "N" in "Mamer Gun N Mouse".
    private func slot(for cursor: CursorState) -> Int? {
        if let player = cursor.player {
            return player
        }
        guard let digit = cursor.name.filter(\.isNumber).first else { return nil }
        return Int(String(digit))
    }

    private func finish() {
        guard let gunA = gunACursor else { return }
        let passA = Array(samples[0..<Self.targets.count])
        guard let configA = makeConfig(from: passA) else {
            // Invalid samples: restart the whole sequence.
            restart(message: failureMessage(for: passA))
            return
        }
        if let gunB = cursors.cursors.first(where: { $0.id != 0 && $0.id != gunA.id }) {
            guard let slotA = slot(for: gunA), let slotB = slot(for: gunB), slotA != slotB else {
                overlay.message = "Gun slots could not be identified (gun names: \(gunA.name), \(gunB.name)). Press Esc to cancel."
                return
            }
            let passB = Array(samples[Self.targets.count..<Self.targets.count * 2])
            guard let configB = makeConfig(from: passB) else {
                // Invalid samples: restart the whole two-gun sequence.
                restart(message: failureMessage(for: passB))
                return
            }
            tearDown()
            NSCursor.unhide()
            onFinish([slotA: configA, slotB: configB])
            return
        }
        // Single gun attached: calibrate it alone. Slot 2 stays
        // uncalibrated until the second gun is plugged in and
        // calibration runs again.
        guard let slotA = slot(for: gunA) else {
            overlay.message = "Gun slot could not be identified (gun name: \(gunA.name)). Press Esc to cancel."
            return
        }
        tearDown()
        NSCursor.unhide()
        onFinish([slotA: configA])
    }

    /// Clears the session and shows the first target again.
    private func restart(message: String) {
        step = 0
        samples.removeAll()
        gunACursor = nil
        showTarget()
        overlay.message = "\(message) \(overlay.message)"
    }

    /// What to tell the user when a pass's samples fail validation. All four
    /// samples landing on the same point means the cursor's axes are frozen
    /// (a stale dext generation holding the gun reports buttons but not
    /// fresh positions) — replugging is the remedy, not re-aiming.
    private func failureMessage(for passSamples: [(x: Double, y: Double)]) -> String {
        let xs = passSamples.map(\.x)
        let ys = passSamples.map(\.y)
        if let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
           maxX - minX < 0.005, maxY - minY < 0.005 {
            return "Gun position is not tracking (frozen axes) — unplug both guns, plug them back in, then restart calibration."
        }
        return "Samples out of order — starting over."
    }

    /// Bounds from one pass's four samples, nil when the order is wrong.
    private func makeConfig(from passSamples: [(x: Double, y: Double)]) -> GunCalibrationConfig? {
        let left = passSamples[0].x
        let right = passSamples[1].x
        let top = passSamples[2].y
        let bottom = passSamples[3].y
        guard right > left, bottom > top else { return nil }
        // Cursor positions are normalized against the virtual devices'
        // 0...4095 range; MAME reads the same values raw.
        return GunCalibrationConfig(
            xMin: left * 4095,
            xMax: right * 4095,
            yMin: top * 4095,
            yMax: bottom * 4095
        )
    }

    private func cancel() {
        tearDown()
        NSCursor.unhide()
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

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()

        if let banner {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 160, weight: .heavy),
                .foregroundColor: NSColor.systemYellow,
            ]
            let text = banner as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(
                at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                withAttributes: attrs
            )
        }

        let center = NSPoint(x: target.x * bounds.width, y: (1 - target.y) * bounds.height)
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - 28, y: center.y - 28, width: 56, height: 56))
        ring.lineWidth = 3
        NSColor.systemYellow.setStroke()
        ring.stroke()
        let dot = NSBezierPath(ovalIn: NSRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
        NSColor.systemYellow.setFill()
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
