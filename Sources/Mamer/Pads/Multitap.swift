import Foundation

/// What the user wants of a console's multitap. Raw values are saved in
/// layouts: do not rename them.
enum MultitapChoice: String, Codable, CaseIterable, Sendable {
    case automatic, on, off
}

/// What a launch does with the multitap.
enum MultitapState: Equatable, Sendable {
    case plugged, unplugged
    /// Left as the emulator's own settings have it.
    case usersOwn
}

/// When a console's multitap goes in by itself. Games not written for one
/// may stop answering their controllers, so it is never plugged in for
/// fewer than three players.
enum MultitapPolicy: Sendable {
    /// Whenever a third player has a pad.
    case whenNeeded
    /// Then too, but only for games known to take one.
    case whenSupported
    /// Only if the user asks: it stops most other games from working.
    case onRequest

    var choices: [MultitapChoice] { self == .onRequest ? [.off, .on] : [.automatic, .on, .off] }
    var defaultChoice: MultitapChoice { choices[0] }

    /// - Parameters:
    ///   - choice: nil when the user never chose.
    ///   - players: numbers of the players with a connected pad.
    ///   - isSupported: whether the game takes one; nil when not known.
    func state(choice: MultitapChoice?, players: [Int], isSupported: Bool?, isLightGun: Bool) -> MultitapState {
        let isNeeded = players.contains { $0 > 2 }
        switch choice {
        case .on: return isNeeded ? .plugged : .usersOwn
        case .off: return .unplugged
        case .automatic, nil:
            let isWelcome = switch self {
            case .whenNeeded: isSupported ?? true
            case .whenSupported: isSupported ?? false
            case .onRequest: false
            }
            return isNeeded && isWelcome && !isLightGun ? .plugged : .usersOwn
        }
    }
}

/// How PlayStation 1 and 2 games number players on multitaps. DuckStation
/// and PCSX2 name the slots alike: pads 1 and 2 are 1A and 2A, pads 3 to 5
/// are 1B to 1D, and pads 6 to 8 are 2B to 2D.
enum PlayStationMultitap {
    /// Players fill the first multitap, then the second.
    private static let pads = [1, 3, 4, 5, 2, 6, 7, 8]

    /// The emulator's number for a player's pad; nil without a slot.
    static func pad(forPlayer player: Int, _ state: MultitapState) -> Int? {
        guard state == .plugged else { return player <= 2 ? player : nil }
        return pads.indices.contains(player - 1) ? pads[player - 1] : nil
    }

    /// Whether the console's second port needs one as well.
    static func needsSecond(_ players: [PlayerPad]) -> Bool { players.contains { $0.player > 5 } }
}
