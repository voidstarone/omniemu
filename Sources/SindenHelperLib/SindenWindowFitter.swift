import AppKit
import ApplicationServices

/// Where an emulator window should sit so it lies wholly inside the border:
/// the display frame inset by the border thickness on every side. Works in
/// CoreGraphics display coordinates (origin top-left).
public enum SindenWindowFit {
    public static func targetFrame(displayBounds: CGRect, thicknessFraction: Double) -> CGRect {
        let thickness = CGFloat(thicknessFraction) * displayBounds.height
        return displayBounds.insetBy(dx: thickness, dy: thickness)
    }

    /// A window found for the target process, plus the bounds of the display
    /// it lives on.
    public struct WindowInfo: Equatable {
        public let windowFrame: CGRect
        public let displayBounds: CGRect
    }
}

/// Repeatedly positions and resizes an emulator window so the game stays
/// wholly inside the tracking border, using the Accessibility API (the user
/// grants permission once). Polls rather than observing: emulators resize
/// and re-center their windows at startup, and SDL ignores one-shot changes.
@MainActor
public protocol SindenWindowFitting: AnyObject {
    func start()
    func stop()
    /// Reports the game content rect in global CoreGraphics coordinates
    /// (top-left origin) after each fit, so the border hugs the window
    /// chrome-free.
    var onWindowFitted: ((CGRect) -> Void)? { get set }
}

@MainActor
public final class SindenWindowFitter: SindenWindowFitting {
    private let pid: Int32
    private let thicknessFraction: Double
    private let windowInfo: (Int32) -> SindenWindowFit.WindowInfo?
    private let setWindowFrame: (Int32, CGRect) -> Void
    private var timer: Timer?
    private var promptedForTrust = false
    /// Height of a titled window's chrome above its content, in points.
    /// Used to report the content rect the border should hug.
    static let titleBarHeight: CGFloat = 28
    /// Reports the game content rect in global CoreGraphics coordinates
    /// (top-left origin) after each fit, so the border hugs the window
    /// chrome-free.
    public var onWindowFitted: ((CGRect) -> Void)?

    public init(
        pid: Int32,
        thicknessFraction: Double,
        windowInfo: @escaping (Int32) -> SindenWindowFit.WindowInfo?,
        setWindowFrame: @escaping (Int32, CGRect) -> Void
    ) {
        self.pid = pid
        self.thicknessFraction = thicknessFraction
        self.windowInfo = windowInfo
        self.setWindowFrame = setWindowFrame
    }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard !AXIsProcessTrusted() else {
            fitOnce()
            return
        }
        if !promptedForTrust {
            promptedForTrust = true
            // Shows the system Accessibility dialog once; the fitter starts
            // working on a later tick after the user grants permission.
            let promptKey = "AXTrustedCheckOptionPrompt"
            AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
    }

    private func fitOnce() {
        guard let info = windowInfo(pid) else { return }
        let frame = info.windowFrame
        // Fullscreen games (window covers the display) cannot be resized;
        // the border simply overlays the screen edges.
        let coversDisplay = abs(frame.minX - info.displayBounds.minX) <= 2
            && abs(frame.minY - info.displayBounds.minY) <= 2
            && abs(frame.width - info.displayBounds.width) <= 2
            && abs(frame.height - info.displayBounds.height) <= 2
        if coversDisplay {
            onWindowFitted?(info.displayBounds)
            return
        }
        let target = SindenWindowFit.targetFrame(
            displayBounds: info.displayBounds,
            thicknessFraction: thicknessFraction
        )
        let slop: CGFloat = 2
        let needsFit = abs(frame.minX - target.minX) > slop
            || abs(frame.minY - target.minY) > slop
            || abs(frame.width - target.width) > slop
            || abs(frame.height - target.height) > slop
        let fitted = needsFit ? target : frame
        if needsFit {
            setWindowFrame(pid, target)
        }
        // The content rect sits below the title bar; the border hugs it so
        // the window chrome is covered by the top strip.
        onWindowFitted?(
            CGRect(
                x: fitted.minX,
                y: fitted.minY + Self.titleBarHeight,
                width: fitted.width,
                height: fitted.height - Self.titleBarHeight
            )
        )
    }
}

/// Live CoreGraphics/Accessibility access used by `SindenWindowFitter` in
/// the helper process.
public enum SindenWindowTools {
    /// Window frame and its display's bounds for a process, in CoreGraphics
    /// display coordinates (origin top-left of the primary display).
    public static func windowInfo(pid: Int32) -> SindenWindowFit.WindowInfo? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var windowFrame: CGRect?
        var displayBounds: CGRect?
        for window in list {
            guard let owner = window[kCGWindowOwnerPID as String] as? Int, owner == Int(pid) else { continue }
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let x = bounds["X"] as? Double,
                  let y = bounds["Y"] as? Double,
                  let width = bounds["Width"] as? Double,
                  let height = bounds["Height"] as? Double
            else { continue }
            windowFrame = CGRect(x: x, y: y, width: width, height: height)
            break
        }
        guard let windowFrame else { return nil }

        // Pick the display whose area overlaps the window most.
        var bestOverlap: CGFloat = 0
        var displayID = CGMainDisplayID()
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &ids, &displayCount)
        for id in ids {
            let bounds = CGDisplayBounds(id)
            let overlap = windowFrame.intersection(bounds)
            let area = overlap.width * overlap.height
            if area > bestOverlap {
                bestOverlap = area
                displayID = id
                displayBounds = bounds
            }
        }
        if displayBounds == nil {
            displayBounds = CGDisplayBounds(displayID)
        }
        guard let displayBounds else { return nil }
        return SindenWindowFit.WindowInfo(windowFrame: windowFrame, displayBounds: displayBounds)
    }

    /// Sets a process's first window frame via the Accessibility API.
    public static func setWindowFrame(pid: Int32, frame: CGRect) {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement],
              let window = windows.first
        else { return }
        var position = frame.origin
        var size = frame.size
        if let axPosition = AXValueCreate(.cgPoint, &position) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, axPosition)
        }
        if let axSize = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, axSize)
        }
    }
}
