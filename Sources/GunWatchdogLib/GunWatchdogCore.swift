import Foundation

/// Decision logic for the gun watchdog daemon.
///
/// The scratch `gunwarp` tools warp the system cursor to the virtual gun
/// mouse position. If a gunwarp outlives the conditions that justify it —
/// the guns unplugged, or cursor control never explicitly enabled — it
/// keeps re-asserting the last gun position, pinning the cursor at the
/// screen edge forever. The watchdog keeps gunwarp alive only while the
/// user has explicitly enabled gun cursor control AND at least one gun is
/// plugged in; the daemon watches both conditions as events and kills
/// gunwarp the moment either stops holding.
public enum GunWatchdogCore {
    /// Product IDs of the physical RetroShooter guns (classic PIDs
    /// 0x5750/0x5751 and RS3 Reaper PIDs 0x5740/0x5741, VID 0x0483).
    /// Presence of any of these counts as "a gun is plugged in".
    public static let physicalGunPIDs: Set<Int32> = [0x5750, 0x5751, 0x5740, 0x5741]

    /// True when the explicit cursor-control opt-in reads enabled.
    /// Missing or unreadable flag contents mean disabled (the default).
    public static func cursorControlEnabled(flagContents: String?) -> Bool {
        flagContents?.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    /// True when gunwarp processes must die given the current state.
    /// gunwarp survives only while cursor control is explicitly enabled
    /// AND at least one gun is present.
    public static func shouldKillGunwarp(gunsPresent: Bool, cursorControlEnabled: Bool) -> Bool {
        !(gunsPresent && cursorControlEnabled)
    }

    /// Parses `pgrep -f gunwarp` output (one PID per line) into PIDs.
    public static func parsePIDs(_ output: String) -> [pid_t] {
        output.split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
    }
}

/// The explicit cursor-control opt-in flag the Mamer app writes and the
/// gun watchdog daemon watches. Lives in `/var/tmp` so both the app and
/// the root LaunchDaemon can touch it without any TCC grant. Contents
/// "1" = enabled; anything else or a missing file = disabled.
public enum GunCursorFlagStore {
    public static let path = "/var/tmp/com.tlee.Mamer.gun-cursor-enabled"

    /// Writes the flag atomically (replace), so the daemon's dispatch
    /// source sees delete/rename events and re-arms on the new file.
    @discardableResult
    public static func sync(enabled: Bool, path: String = Self.path) -> Bool {
        do {
            try (enabled ? "1" : "0").write(toFile: path, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    public static func readContents(path: String = Self.path) -> String? {
        try? String(contentsOfFile: path, encoding: .utf8)
    }
}
