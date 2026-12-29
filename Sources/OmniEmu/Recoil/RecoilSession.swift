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
        var tracker = AmmoTracker()
        var isOpen = false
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
            var controlModeEntered = false
            do {
                try gun.open()
                states[index].isOpen = true
                try gun.perform(.enterControlMode)
                controlModeEntered = true
                if let screenMode, gun.capabilities.contains(.screenMode) {
                    try gun.perform(screenMode)
                }
                log("Recoil: \(gun.descriptor.playerLabel) \(gun.descriptor.driverTypeID) armed (\(gun.descriptor.serialPath))")
            } catch {
                // A gun left in external control mode ignores its own
                // trigger even though the session records it closed; undo
                // the mode before releasing the port.
                if controlModeEntered {
                    try? gun.perform(.exitControlMode)
                }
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

        // 2. Built-in rules, matched on output-name heuristics. The name
        // grammar and ammo state machine live in their own types.
        guard let event = RecoilOutputRouter.route(lowercasedName: lower, value: value),
              let index = gunIndex(event.player) else { return }
        switch event.kind {
        case .recoil:
            guard let feedback = states[index].tracker.recoilRising() else { return }
            perform(actions(for: feedback, gun: guns[index]), on: index)
        case .ammo(let count):
            let feedback = states[index].tracker.ammo(count: count)
            perform(actions(for: feedback, gun: guns[index]), on: index)
        case .reloadStarted:
            let feedback = states[index].tracker.reload(prompting: true)
            perform(actions(for: feedback, gun: guns[index]), on: index)
        case .reloadFinished:
            let feedback = states[index].tracker.reload(prompting: false)
            perform(actions(for: feedback, gun: guns[index]), on: index)
        case .damage:
            perform(.rumble, on: index)
        }
    }

    /// What the session wants the gun to express. All capability branching
    /// lives in `actions(for:gun:)`, so a new capability means editing one
    /// table instead of every output handler.
    /// Maps feedback to concrete gun actions by capability. Slide guns
    /// express reload state mechanically; other guns fire with ammo context
    /// when they support it and show the count on their LEDs.
    private func actions(for feedback: AmmoTracker.Feedback, gun: LightGunDevice) -> [GunAction] {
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
                do {
                    try guns[index].sendRaw(Array(payload.utf8))
                } catch {
                    log("Recoil: cmw write to \(guns[index].descriptor.serialPath) failed: \(error.localizedDescription)")
                }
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
}
