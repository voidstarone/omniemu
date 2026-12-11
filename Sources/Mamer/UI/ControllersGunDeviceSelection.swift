import Foundation
import GunCalibrationLib

/// What a MAME device probe says about the guns: which device index each
/// player slot should use, and the status line explaining it. AppKit-free
/// so the assignment rules are unit tested without the Controllers tab.
struct GunDeviceSelection: Equatable {
    /// Light gun device indices (GUNCODE_n) for players 1 and 2; nil when
    /// the probe found no usable pair, so the popups keep their values.
    var gunPlayer1: Int?
    var gunPlayer2: Int?
    /// Gun stick JOYCODE indices by player slot; nil means no stick
    /// matched that slot by name and the popup keeps its value.
    var stickPlayer1: Int?
    var stickPlayer2: Int?
    /// One line for the tab's status label.
    var statusText: String

    private static let gunSlotPattern = "Gun ([12]) Stick"

    /// Derives the selection from the devices MAME listed. With two or
    /// more lightgun devices (virtual-HID mode: GUNCODE_1 = slot 1,
    /// GUNCODE_2 = slot 2) the first two are the guns; otherwise the last
    /// two mice. Sticks match by name ("Mamer Gun N Stick"); no match
    /// means unassigned, never a guess, so a fight stick cannot fire a
    /// gun's START.
    static func resolve(devices: [MAMEInputListParser.Device]) -> GunDeviceSelection {
        let lightguns = MAMEInputListParser.devices(devices, of: .lightgun)
            .sorted { $0.index < $1.index }
        let mice = MAMEInputListParser.devices(devices, of: .mouse)
        var selection = GunDeviceSelection(statusText: "")
        var parts: [String] = []

        if lightguns.count >= 2 {
            selection.gunPlayer1 = lightguns[0].index
            selection.gunPlayer2 = lightguns[1].index
            parts.append("\(lightguns.count) lightguns (guns set to \(lightguns[0].index) and \(lightguns[1].index))")
        } else if mice.count >= 2 {
            let p1 = mice[mice.count - 2].index
            let p2 = mice[mice.count - 1].index
            selection.gunPlayer1 = p1
            selection.gunPlayer2 = p2
            parts.append("\(mice.count) mice (guns set to \(p1) and \(p2))")
        } else if !lightguns.isEmpty || !mice.isEmpty {
            parts.append("gun devices missing — plug both guns in for gun detection")
        }

        let sticks = MAMEInputListParser.devices(devices, of: .joystick)
        var stickIndexBySlot: [Int: Int] = [:]
        for stick in sticks {
            if let slot = gunStickSlot(named: stick.name) {
                stickIndexBySlot[slot] = stick.index
            }
        }
        selection.stickPlayer1 = stickIndexBySlot[1]
        selection.stickPlayer2 = stickIndexBySlot[2]
        if stickIndexBySlot.isEmpty, !sticks.isEmpty {
            parts.append("\(sticks.count) joysticks listed, but no gun sticks matched by name — plug the guns in and re-run Detect")
        } else if !stickIndexBySlot.isEmpty {
            parts.append("gun sticks set to \(stickIndexBySlot[1].map(String.init) ?? "—") and \(stickIndexBySlot[2].map(String.init) ?? "—")")
        }

        selection.statusText = parts.isEmpty
            ? "MAME saw no guns or mice — plug the controllers in and try again."
            : "MAME saw \(parts.joined(separator: "; ")). Swap the two popups if the players come out reversed."
        return selection
    }

    /// The player slot (1 or 2) a joystick named "... Gun N Stick" serves.
    static func gunStickSlot(named name: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: gunSlotPattern) else { return nil }
        let range = NSRange(name.startIndex..., in: name)
        guard let match = regex.firstMatch(in: name, range: range),
              let slotRange = Range(match.range(at: 1), in: name) else { return nil }
        return Int(name[slotRange])
    }
}

/// The copy the Controllers tab shows for each scanned gun.
enum GunDeviceStatusCopy {
    /// One line per fact worth showing about a detected device.
    static func lines(for gun: DetectedGun) -> [String] {
        var lines: [String] = []
        switch gun.model {
        case .virtualGunMouse:
            if let slot = gun.virtualSlot {
                lines.append("Virtual gun mouse for slot \(slot) — MAME registers it as lightgun device GUNCODE_\(slot).")
            }
        case .virtualGunStick:
            if let slot = gun.virtualSlot {
                lines.append("Virtual gun stick for slot \(slot) — carries the gun's buttons for joystick ports.")
            }
        case .rs3Reaper:
            lines.append("RS3 Reaper gun: absolute mouse + keyboard + joystick interfaces (manual §5.3.5).")
            lines.append("Its keys identify the DIP player position: arrow keys mean 1P, the 2P key set types letters only (the layouts share \"Y\" and \"6\", which classify neither).")
        case .retroShooter:
            lines.append("Retro Shooter gun: absolute mouse + keyboard. D-pad arrows = player 2 gun, letters = player 1 gun.")
        case .unknown:
            lines.append("No Mamer profile for this device.")
        }
        if gun.seizedByDext {
            lines.append("Seized by the MamerGunHID system extension — MAME never sees this device directly; its virtual pair above does.")
        }
        if let player = gun.player {
            lines.append("Gun switch reads player \(player).")
        }
        return lines
    }
}
