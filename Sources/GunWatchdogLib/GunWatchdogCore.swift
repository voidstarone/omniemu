import FileAccess
import Foundation
import GunIdentity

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
    /// Product IDs of the physical RetroShooter RS3 Reaper guns:
    /// 0x5750/0x5751 are the Reapers on the cabinet (P1/P2),
    /// 0x5740/0x5741 the numbering the manual documents — the shared
    /// `PhysicalGunIdentity.rs3ReaperProductIDs` table, the same guns the
    /// app classifies as Reapers. Presence of any of these counts as "a
    /// gun is plugged in".
    public static let physicalGunPIDs: Set<Int32> = Set(
        PhysicalGunIdentity.rs3ReaperProductIDs.map { Int32($0) }
    )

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

    /// `ps` arguments that list every process as "<pid> <executable>",
    /// one per line and without a header: the input `gunwarpPIDs` parses.
    public static let processListArguments = ["-axo", "pid=,comm="]

    /// True when an executable path (or bare name) is one of the scratch
    /// gunwarp tools: basename `gunwarp`, optionally followed by digits
    /// (`gunwarp2`, `gunwarp3`). The match is on the executable's own
    /// name, never on the arguments: the daemon runs as root and must not
    /// kill a process that merely mentions "gunwarp" in its argv (an
    /// editor with gunwarp.c open, a `grep gunwarp`).
    public static func isGunwarpExecutable(_ executable: String) -> Bool {
        let name = executable.split(separator: "/").last.map(String.init) ?? ""
        let prefix = "gunwarp"
        guard name.hasPrefix(prefix) else { return false }
        return name.dropFirst(prefix.count).allSatisfy { ("0"..."9").contains($0) }
    }

    /// PIDs of the gunwarp tools in a `ps -axo pid=,comm=` listing. Each
    /// line is a PID followed by the executable path, which may contain
    /// spaces. `ownPID` (the daemon itself) is never returned.
    public static func gunwarpPIDs(processList: String, excluding ownPID: pid_t) -> [pid_t] {
        processList.split(whereSeparator: \.isNewline).compactMap { line -> pid_t? in
            let trimmed = line.drop(while: \.isWhitespace)
            guard let separator = trimmed.firstIndex(where: \.isWhitespace),
                  let pid = pid_t(trimmed[..<separator]), pid != ownPID else { return nil }
            let executable = trimmed[separator...].trimmingCharacters(in: .whitespaces)
            return isGunwarpExecutable(executable) ? pid : nil
        }
    }
}

/// The explicit cursor-control opt-in flag the OmniEmu app writes and the
/// gun watchdog daemon watches. Lives in `/var/tmp` so both the app and
/// the root LaunchDaemon can touch it without any TCC grant. Contents
/// "1" = enabled; anything else or a missing file = disabled.
public struct GunCursorFlagStore: Sendable {
    public static let path = "/var/tmp/com.tlee.OmniEmu.gun-cursor-enabled"

    private let files: FileSystem
    private let file: URL

    public init(files: FileSystem, path: String = Self.path) {
        self.files = files
        file = URL(fileURLWithPath: path)
    }

    /// Writes the flag atomically (replace), so the daemon's dispatch
    /// source sees delete/rename events and re-arms on the new file.
    @discardableResult
    public func sync(enabled: Bool) -> Bool {
        do {
            try files.writeData(Data((enabled ? "1" : "0").utf8), to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public func readContents() -> String? {
        (try? files.readData(from: file)).flatMap { String(data: $0, encoding: .utf8) }
    }
}
