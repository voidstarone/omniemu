import Foundation

/// Classifies MAME output names for the built-in feedback rules and parses
/// the player tag out of a name. Extracted from RecoilSession so the name
/// grammar lives in one place instead of scattered through the session.
enum RecoilOutputRouter {
    enum Kind: Equatable {
        case recoil
        case ammo(Int)
        case reloadStarted
        case reloadFinished
        case damage
    }

    struct Event: Equatable {
        let player: Int
        let kind: Kind
    }

    /// Routes a lowercased built-in output name to a feedback event.
    /// Names without a player tag default to player 1. Nil when no
    /// built-in rule handles the name.
    static func route(lowercasedName name: String, value: Int) -> Event? {
        guard let player = playerIndex(in: name) else { return nil }
        if name.contains("recoil") {
            // Only the rising edge fires a shot; falling edges are no-ops
            // (the session still records the value for edge detection).
            guard value == 1 else { return nil }
            return Event(player: player, kind: .recoil)
        } else if name.contains("ammo") || name.contains("bullet") || name.contains("clip") {
            return Event(player: player, kind: .ammo(value))
        } else if name.contains("reload") {
            return Event(player: player, kind: value == 1 ? .reloadStarted : .reloadFinished)
        } else if name.contains("damage") || name.contains("hurt") || name.contains("hit") {
            guard value == 1 else { return nil }
            return Event(player: player, kind: .damage)
        }
        return nil
    }

    /// Detects which player an output name belongs to ("P1", "1P", "player2",
    /// "P3"...); names without a player tag default to player 1 for the
    /// built-in feedback outputs.
    static func playerIndex(in lowercasedName: String) -> Int? {
        if let player = playerNumber(in: lowercasedName) { return player }
        if lowercasedName.contains("recoil") || lowercasedName.contains("reload")
            || lowercasedName.contains("ammo") || lowercasedName.contains("damage") {
            return 1
        }
        return nil
    }

    /// Parses a 1-based player tag ("p2", "2p" or "player2") out of an
    /// output name. Any player number works, not just P1/P2.
    static func playerNumber(in name: String) -> Int? {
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
