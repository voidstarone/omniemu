import Foundation

/// Who fired which aim-calibration pass, and whether the run has ended.
/// AppKit-free so the overlay's bookkeeping is unit tested without a window.
struct AimCalibrationProgress {
    /// Cursor that fired the first pass; the second pass ignores it so the
    /// other gun must fire.
    private(set) var gunA: CursorState?
    /// Cursor that fired the second pass. Recorded from its shots: with
    /// more than two cursors attached, "any cursor that is not gun A" can
    /// name a gun that never fired.
    private(set) var gunB: CursorState?
    /// Set once the result is shown; shots and Esc are ignored from then on.
    private(set) var finished = false

    /// Esc aborts only while the run is still collecting shots. Once the
    /// result is on screen it is already being handed back.
    var canCancel: Bool { !finished }

    /// Records the cursor behind an accepted shot of `pass` (0 or 1). The
    /// first shot of a pass names its gun.
    mutating func recordShot(by cursor: CursorState, pass: Int) {
        if pass == 0 {
            if gunA == nil { gunA = cursor }
        } else if gunB == nil {
            gunB = cursor
        }
    }

    /// Forgets the shooter of `pass` and of every later pass, for a redo.
    mutating func restart(fromPass pass: Int) {
        if pass == 0 { gunA = nil }
        gunB = nil
    }

    mutating func markFinished() {
        finished = true
    }
}
