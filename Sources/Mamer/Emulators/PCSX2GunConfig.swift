import Foundation
import GunCalibrationLib

/// Keeps a GunCon2 plugged into each of PCSX2's USB ports, bound to the
/// MamerGunHID gun pads, so the guns work however PCSX2 is started (from
/// Mamer or by hand). A GunCon2 in a USB port is inert in games that do
/// not use one.
///
/// PCSX2 has no per-game file Mamer can name up front (game settings are
/// keyed by the ELF CRC), so the `[USB1]`/`[USB2]` sections of the global
/// `PCSX2.ini` are set. The user's original sections are saved once to a
/// backup file next to the ini (never overwritten: its presence means
/// Mamer's sections are installed) so `restore()` can undo it.
///
/// Aim: GunCon2's `Relative*` half-axis bindings are absolute despite the
/// name (`GetAbsolutePositionFromRelativeAxes`: `(axis + 1) / 2` of the
/// window), so the pad's absolute left stick tracks the gun 1:1, the same
/// math DuckStation's GunCon uses.
///
/// Devices: PCSX2 binds SDL devices by player index (`SDL-<n>`), and IOKit
/// enumeration order is random per launch. The pads' "GamePad-N" identity
/// pins them to fixed indexes (`GunSDLIdentity.padPlayerIndex`).
final class PCSX2GunConfigWriter: EmulatorGunConfigurator {
    private let iniURL: URL
    private let fileSystem: FileSystem
    private let reader: EmulatorConfigFileReader

    /// USB ports PCSX2 exposes; port N is played by gun slot N.
    nonisolated static let ports = 1...2

    init(
        iniURL: URL = PCSX2GunConfigWriter.defaultIniURL(),
        fileSystem: FileSystem = DefaultFileSystem()
    ) {
        self.iniURL = iniURL
        self.fileSystem = fileSystem
        self.reader = EmulatorConfigFileReader(fileSystem: fileSystem)
    }

    /// `~/Library/Application Support/PCSX2/inis/PCSX2.ini`, where PCSX2
    /// keeps its base settings on macOS (non-portable installs).
    nonisolated static func defaultIniURL(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        home
            .appendingPathComponent("Library/Application Support/PCSX2/inis/PCSX2.ini")
    }

    /// Where the user's original USB sections wait while Mamer's are live.
    var backupURL: URL {
        iniURL.appendingPathExtension("mamer-usb-backup")
    }

    /// Undo: puts the user's USB sections back and drops the backup.
    /// No-op when Mamer's sections are not installed.
    func restore() {
        guard fileSystem.fileExists(atPath: backupURL.path) else { return }
        guard let ini = reader.read(iniURL).text, let backup = reader.read(backupURL).text else {
            NSLog("Mamer PCSX2: cannot read %@ or its backup; leaving GunCon2 ports in place", iniURL.path)
            return
        }
        var text = ini
        for port in Self.ports {
            let name = Self.sectionName(port: port)
            let original = INISectionEditor.body(ofSection: name, in: backup) ?? ["Type = None"]
            text = INISectionEditor.replacingSection(name, body: original, in: text)
        }
        do {
            try fileSystem.writeData(Data(text.utf8), to: iniURL, options: .atomic)
            try fileSystem.removeItem(at: backupURL)
        } catch {
            NSLog("Mamer PCSX2: failed to restore USB settings: %@", error.localizedDescription)
        }
    }

    /// Writes the GunCon2 sections (idempotent). Run at startup and before
    /// each PCSX2 launch: PCSX2 rewrites its ini when settings change.
    func install() {
        guard let ini = readIniForInstall() else { return }
        do {
            // Back up only the user's originals: an existing backup means
            // the ini already holds Mamer's sections (crashed session).
            if !fileSystem.fileExists(atPath: backupURL.path) {
                var backup = ""
                for port in Self.ports {
                    let name = Self.sectionName(port: port)
                    if let body = INISectionEditor.body(ofSection: name, in: ini) {
                        backup = INISectionEditor.replacingSection(name, body: body, in: backup)
                    }
                }
                try fileSystem.writeData(Data(backup.utf8), to: backupURL, options: .atomic)
            }
            var text = ini
            for port in Self.ports {
                text = INISectionEditor.replacingSection(Self.sectionName(port: port), body: Self.gunConBody(slot: port), in: text)
            }
            try fileSystem.writeData(Data(text.utf8), to: iniURL, options: .atomic)
        } catch {
            NSLog("Mamer PCSX2: failed to write GunCon2 settings: %@", error.localizedDescription)
        }
    }

    /// PCSX2 reads its USB ports at startup, so the sections are
    /// reinstalled before every launch. The settings are global, not per
    /// game: both arguments are ignored.
    func prepareForLaunch(of game: GameDefinition, lightGuns: Bool) {
        install()
    }

    /// The ini text to edit, or nil (logged with the actual reason) when
    /// there is nothing safe to edit.
    private func readIniForInstall() -> String? {
        switch reader.read(iniURL) {
        case .text(let ini):
            return ini
        case .missing:
            // No ini yet means PCSX2 has never finished its setup wizard;
            // writing a partial file would skip it.
            NSLog("Mamer PCSX2: %@ missing; run PCSX2 once to create it, guns not configured", iniURL.path)
        case .unreadable(let reason):
            NSLog("Mamer PCSX2: cannot read %@ (%@); guns not configured", iniURL.path, reason)
        case .notUTF8:
            NSLog("Mamer PCSX2: %@ is not UTF-8 text; leaving it untouched, guns not configured", iniURL.path)
        }
        return nil
    }

    nonisolated static func sectionName(port: Int) -> String {
        "USB\(port)"
    }

    /// One USB port as GunCon2 bound to a gun slot's pad. Keys are
    /// `guncon2_<binding>` (PCSX2 `USB::GetConfigSubKey`); bindings use
    /// the pad's SDL gamepad layout from `GunGamepadMapping`:
    /// FaceSouth = trigger (also Calibration Shot), FaceEast = side
    /// button / pedal (B), FaceWest = magazine (A), FaceNorth =
    /// front-barrel reload key (shoots offscreen, which is how GunCon2
    /// games reload), Back = rear-barrel aux key (GunCon2 Start, needed
    /// to start most games), Start = the 3/4 key (Select), LeftShoulder
    /// = d-pad center press (C), d-pad = d-pad.
    ///
    /// Calibration Shot on the trigger: Time Crisis-style setup screens
    /// only accept PCSX2's emulated calibration (trigger held ~12 frames,
    /// the last 5 reported at (0, 0) like a real GunCon2 seeing a black
    /// frame); a plain trigger never passes them. Cost: every shot does
    /// the same, capping fire rate near 5/s and possibly reading as an
    /// offscreen shot in games that reload that way. Chosen for one-button
    /// simplicity (user decision 2026-12-09).
    ///
    /// Pedal on GunCon B: Time Crisis 2/3 take cover with B, and the RS3
    /// Reaper's foot pedal sends the side button's signal (FaceEast), so
    /// B there lets the pedal work as the cover pedal (user, 2026-12-10).
    nonisolated static func gunConBody(slot: Int) -> [String] {
        let device = "SDL-\(GunSDLIdentity.padPlayerIndex(slot: slot))"
        let buttons = buttonBindings.map { (name: $0.name, input: $0.button.sdlGamepadName) }
        let aim = GunConBindings.aim.map { (name: $0.name, input: $0.sign + $0.axis.sdlGamepadName) }
        return ["Type = guncon2"] + (buttons + aim).map { "guncon2_\($0.name) = \(device)/\($0.input)" }
    }

    /// GunCon2 buttons on a gun pad, in the order they are written (see
    /// `gunConBody` for why each lands where it does).
    nonisolated static let buttonBindings: [(name: String, button: GunPadButton)] = [
        ("Trigger", .faceSouth),
        ("Recalibrate", .faceSouth),
        ("A", .faceWest),
        ("B", .faceEast),
        ("ShootOffscreen", .faceNorth),
        ("Start", .back),
        ("Select", .start),
        ("C", .leftShoulder),
        ("Up", .dpadUp),
        ("Down", .dpadDown),
        ("Left", .dpadLeft),
        ("Right", .dpadRight),
    ]

    /// SDL hint hiding gun devices PCSX2 must not see during a gun session:
    /// the physical guns and the per-gun sticks. They would otherwise grab
    /// the low SDL indexes, where the user's own pad bindings (`SDL-0`)
    /// live, and fire DualShock2 buttons with every trigger pull. The pads
    /// stay visible: they are what the GunCon2 ports bind.
    nonisolated static let hiddenDevicesHint = "SDL_JOYSTICK_BLACKLIST_DEVICES"

    nonisolated static var hiddenDevices: String {
        let pids = GunModel.seizedPIDs.union(GunModel.virtualGunStickPIDs).sorted()
        return pids.map { String(format: "0x0483/0x%04x", $0) }.joined(separator: ",")
    }

    /// Launch environment for PCSX2: gun sessions hide the non-pad gun
    /// devices (appended to any list the user already set).
    nonisolated static func launchEnvironment(lightGuns: Bool, base: [String: String]) -> [String: String] {
        var environment = base
        guard lightGuns else { return environment }
        if let existing = environment[hiddenDevicesHint], !existing.isEmpty {
            environment[hiddenDevicesHint] = existing + "," + hiddenDevices
        } else {
            environment[hiddenDevicesHint] = hiddenDevices
        }
        return environment
    }
}
