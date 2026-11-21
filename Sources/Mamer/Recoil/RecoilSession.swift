import Foundation

/// One game session: owns the gun devices for the duration of a game and
/// turns MAME output events into typed actions, routed per gun by capability.
///
/// Two rule sources, in priority order:
/// 1. Per-game MAMEHooker INI rules (exact output-name match, raw `cmw`
///    actions — the proven community format, passed to the gun untouched).
/// 2. Built-in rules: recoil/ammo/reload/damage output names drive ammo
///    tracking and per-capability actions, so mixed brands work side by
///    side (e.g. P1 RS3 Reaper with slide + P2 GUN4IR with LED display).
///
/// Not thread-safe; all calls must arrive on one serial queue.
final class RecoilSession {
    private struct GunState {
        var bullets = RecoilDefaults.clipSize
        var isOpen = false
        var ammoDriven = false
    }

    let gameName: String
    private let guns: [LightGunDevice]
    private var states: [GunState]
    private let ini: MAMEHookerINI?
    /// `.screen16x9` / `.screen4x3` sent to guns that support screen modes.
    private let screenMode: GunAction?
    private var lastValues: [String: Int] = [:]
    private let log: (String) -> Void

    init(gameName: String,
         guns: [LightGunDevice],
         ini: MAMEHookerINI?,
         screenMode: GunAction?,
         log: @escaping (String) -> Void) {
        self.gameName = gameName
        self.guns = guns
        self.states = Array(repeating: GunState(), count: guns.count)
        self.ini = ini
        self.screenMode = screenMode
        self.log = log
    }

    /// Opens every gun, enters external control mode, runs MameStart actions.
    func begin() {
        for (index, gun) in guns.enumerated() {
            do {
                try gun.open()
                states[index].isOpen = true
                try gun.perform(.enterControlMode)
                if let screenMode, gun.capabilities.contains(.screenMode) {
                    try gun.perform(screenMode)
                }
                log("Recoil: \(gun.descriptor.playerLabel) \(gun.descriptor.driverTypeID) armed (\(gun.descriptor.serialPath))")
            } catch {
                // open() may have succeeded before a later step failed; close
                // unconditionally so the port's fd is never leaked.
                gun.close()
                states[index].isOpen = false
                log("Recoil: failed to arm \(gun.descriptor.serialPath): \(error.localizedDescription)")
            }
        }
        if let ini, !ini.startActions.isEmpty {
            execute(actions: ini.startActions, value: 1)
        }
    }

    /// Exits external control mode, runs MameStop actions, closes every gun.
    func end() {
        if let ini, !ini.stopActions.isEmpty {
            execute(actions: ini.stopActions, value: 0)
        }
        for (index, gun) in guns.enumerated() {
            guard states[index].isOpen else { continue }
            try? gun.perform(.exitControlMode)
            gun.close()
            states[index].isOpen = false
        }
    }

    /// Routes one MAME output event to the matching rule.
    func handleOutput(name: String, value: Int) {
        let lower = name.lowercased()

        // 1. Per-game INI rules win on exact match.
        if let ini, let rule = ini.outputs[lower] {
            let previous = lastValues[lower]
            if rule.firesOnEveryChange {
                execute(actions: rule.onOne, value: value)
                lastValues[lower] = value
                return
            }
            guard previous != value else { return }
            lastValues[lower] = value
            execute(actions: value == 1 ? rule.onOne : rule.onZero, value: value)
            return
        }

        guard lastValues[lower] != value else { return }
        lastValues[lower] = value

        // 2. Built-in rules, matched on output-name heuristics.
        guard let player = playerIndex(in: lower), let index = gunIndex(player) else { return }
        if lower.contains("recoil") {
            handleRecoil(index: index, rising: value == 1)
        } else if lower.contains("ammo") || lower.contains("bullet") || lower.contains("clip") {
            handleAmmo(index: index, count: value)
        } else if lower.contains("reload") {
            handleReload(index: index, prompting: value == 1)
        } else if lower.contains("damage") || lower.contains("hurt") || lower.contains("hit") {
            if value == 1 { perform(.rumble, on: index) }
        }
    }

    // MARK: - Built-in behaviors

    /// A shot: decrement ammo, fire recoil once with the new bullet count
    /// where the gun supports it. When ammo hits zero, guns with a slide
    /// hold it back; others show the empty state.
    private func handleRecoil(index: Int, rising: Bool) {
        guard rising else { return }
        guard !states[index].ammoDriven else { return } // ammo output drives the gun
        let gun = guns[index]
        if states[index].bullets > 1 {
            states[index].bullets -= 1
            perform(actions(for: .shot(bullets: states[index].bullets), gun: gun), on: index)
        } else {
            states[index].bullets = 0
            perform(actions(for: .emptyClip, gun: gun), on: index)
        }
    }

    /// Games with an ammo output: its value drives recoil + display directly.
    private func handleAmmo(index: Int, count: Int) {
        let gun = guns[index]
        states[index].ammoDriven = true
        let bullets = min(max(count, 0), 255)
        states[index].bullets = bullets
        perform(actions(for: bullets >= 1 ? .shot(bullets: bullets) : .reloadStarted, gun: gun), on: index)
    }

    /// Reload output high: reload state. Falling edge: reload done.
    private func handleReload(index: Int, prompting: Bool) {
        let gun = guns[index]
        if prompting {
            states[index].bullets = 0
            perform(actions(for: .reloadStarted, gun: gun), on: index)
        } else {
            states[index].bullets = RecoilDefaults.clipSize
            perform(actions(for: .reloadFinished, gun: gun), on: index)
        }
    }

    /// What the session wants the gun to express. All capability branching
    /// lives in `actions(for:gun:)`, so a new capability means editing one
    /// table instead of every output handler.
    private enum Feedback {
        /// A shot was fired and `bullets` remain.
        case shot(bullets: Int)
        /// The trigger was pulled with an empty clip.
        case emptyClip
        /// A reload began, or an ammo output reported zero.
        case reloadStarted
        /// A reload finished: back to a full clip.
        case reloadFinished
    }

    /// Maps feedback to concrete gun actions by capability. Slide guns
    /// express reload state mechanically; other guns fire with ammo context
    /// when they support it and show the count on their LEDs.
    private func actions(for feedback: Feedback, gun: LightGunDevice) -> [GunAction] {
        let caps = gun.capabilities
        switch feedback {
        case .shot(let bullets):
            var actions: [GunAction] = []
            if caps.contains(.recoil) {
                actions.append(.recoil(ammo: caps.contains(.ammoInRecoil) ? bullets : nil))
            }
            if !caps.contains(.ammoInRecoil), caps.contains(.ammoLED) {
                actions.append(.ledAmmo(bullets))
            }
            return actions
        case .emptyClip:
            if caps.contains(.slideControl) {
                return [.slideHold]
            }
            // No slide: the gun still fires, the display just shows empty.
            // Ammo-carrying recoil commands need an explicit zero; nil means
            // "no ammo context" and renders as a full clip.
            var actions: [GunAction] = [.recoil(ammo: caps.contains(.ammoInRecoil) ? 0 : nil)]
            if caps.contains(.ammoLED) {
                actions.append(.ledAmmo(0))
            }
            return actions
        case .reloadStarted:
            if caps.contains(.slideControl) {
                return [.slideHold]
            }
            return caps.contains(.ammoLED) ? [.ledAmmo(0)] : []
        case .reloadFinished:
            if caps.contains(.slideControl) {
                return [.slideReturn]
            }
            return caps.contains(.ammoLED) ? [.ledAmmo(RecoilDefaults.clipSize)] : []
        }
    }

    // MARK: - Helpers

    /// Maps a 1-based player number to a gun slot. Service-built descriptors
    /// carry an explicit player index; bare descriptors (positional only)
    /// fall back to their list position.
    private func gunIndex(_ player: Int) -> Int? {
        if let index = guns.firstIndex(where: { $0.descriptor.playerIndex == player }) {
            return index
        }
        let positional = player - 1
        guard guns.indices.contains(positional),
              guns[positional].descriptor.playerIndex == 0 else { return nil }
        return positional
    }

    private func perform(_ actions: [GunAction], on index: Int) {
        for action in actions {
            perform(action, on: index)
        }
    }

    private func perform(_ action: GunAction, on index: Int) {
        guard guns.indices.contains(index), states[index].isOpen else { return }
        do {
            try guns[index].perform(action)
        } catch {
            log("Recoil: \(action) to \(guns[index].descriptor.serialPath) failed: \(error.localizedDescription)")
        }
    }

    /// Runs MAMEHooker actions: cmo/cmc/cmw with optional space after the
    /// prefix and port number ("cmw1 Z5" and "cmw 1 F0x2x1" both work).
    /// Port numbers are 1-based and map to the gun order.
    private func execute(actions: [String], value: Int) {
        for rawAction in actions {
            let action = rawAction.replacingOccurrences(of: "%s%", with: String(value))
            guard let (prefix, port, payload) = Self.parseAction(action), port >= 1 else { continue }
            let index = port - 1
            guard guns.indices.contains(index) else { continue }

            switch prefix {
            case "cmw":
                guard states[index].isOpen, let payload, !payload.isEmpty else { continue }
                try? guns[index].sendRaw(Array(payload.utf8))
            case "cmo":
                guard !states[index].isOpen else { continue }
                do {
                    try guns[index].open()
                    states[index].isOpen = true
                } catch {
                    log("Recoil: failed to open \(guns[index].descriptor.serialPath): \(error.localizedDescription)")
                }
            case "cmc":
                guard states[index].isOpen else { continue }
                guns[index].close()
                states[index].isOpen = false
            default:
                break
            }
        }
    }

    /// Splits "cmw 1 F0x2x1" / "cmw1 Z5" into (prefix, port, payload).
    static func parseAction(_ action: String) -> (prefix: String, port: Int, payload: String?)? {
        let trimmed = action.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 4 else { return nil }
        let prefix = String(trimmed.prefix(3))
        guard ["cmw", "cmo", "cmc"].contains(prefix) else { return nil }
        var cursor = trimmed.index(trimmed.startIndex, offsetBy: 3)
        while cursor < trimmed.endIndex, trimmed[cursor] == " " {
            cursor = trimmed.index(after: cursor)
        }
        guard cursor < trimmed.endIndex else { return nil }
        // Port numbers may have more than one digit ("cmw10 Z5").
        let digitsStart = cursor
        while cursor < trimmed.endIndex, trimmed[cursor].isNumber {
            cursor = trimmed.index(after: cursor)
        }
        guard digitsStart != cursor, let port = Int(trimmed[digitsStart..<cursor]) else { return nil }
        while cursor < trimmed.endIndex, trimmed[cursor] == " " {
            cursor = trimmed.index(after: cursor)
        }
        let payload = cursor < trimmed.endIndex ? String(trimmed[cursor...]) : nil
        return (prefix, port, payload)
    }

    /// Detects which player an output name belongs to ("P1", "1P", "player2",
    /// "P3"...); names without a player tag default to player 1 for the
    /// built-in feedback outputs.
    private func playerIndex(in lowercasedName: String) -> Int? {
        if let player = Self.playerNumber(in: lowercasedName) { return player }
        if lowercasedName.contains("recoil") || lowercasedName.contains("reload")
            || lowercasedName.contains("ammo") || lowercasedName.contains("damage") {
            return 1
        }
        return nil
    }

    /// Parses a 1-based player tag ("p2", "2p" or "player2") out of an
    /// output name. Any player number works, not just P1/P2.
    private static func playerNumber(in name: String) -> Int? {
        let characters = Array(name)
        var index = 0
        while index < characters.count {
            if characters[index] == "p" {
                let digitStart: Int
                if characters.count >= index + 6,
                   String(characters[index..<(index + 6)]) == "player" {
                    digitStart = index + 6
                } else {
                    digitStart = index + 1
                }
                if let (number, _) = digits(in: characters, from: digitStart) {
                    return number
                }
            }
            if characters[index].isNumber, index == 0 || !characters[index - 1].isNumber,
               let (number, end) = digits(in: characters, from: index),
               end < characters.count, characters[end] == "p" {
                return number
            }
            index += 1
        }
        return nil
    }

    private static func digits(in characters: [Character], from start: Int) -> (value: Int, end: Int)? {
        var end = start
        while end < characters.count, characters[end].isNumber { end += 1 }
        guard end > start, let value = Int(String(characters[start..<end])) else { return nil }
        return (value, end)
    }
}
