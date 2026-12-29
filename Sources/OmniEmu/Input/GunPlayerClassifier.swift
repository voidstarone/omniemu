import Foundation
import GunCalibrationLib

/// Classifies each gun's player number from the keys its keyboard
/// interface sends, and persists the result per PID through
/// `GunPlayerStore`. Each player's key set has distinctive keys, so a
/// key identifies the DIP player position directly; shared keys (Y, 6)
/// carry no information. The rule lives in `ReaperKeyMap.player(forUsage:)`.
@MainActor
final class GunPlayerClassifier {
    private let store: GunPlayerStore?
    private(set) var playerByPID: [Int32: Int]

    init(store: GunPlayerStore?) {
        self.store = store
        self.playerByPID = store?.load() ?? [:]
    }

    /// Player previously observed (or restored from the store) for a PID.
    func player(forPID pid: Int32) -> Int? {
        playerByPID[pid]
    }

    /// Re-reads persisted assignments. The gun daemon writes player
    /// assignments into the shared store, so a virtual device attach
    /// re-reads to pick up the fresh value.
    func reload() {
        playerByPID = store?.load() ?? playerByPID
    }

    /// Classifies one keyboard usage from a gun and persists the result
    /// when it changes the gun's player: every distinctive key press lands
    /// here, and only the first one after a switch flip is news.
    /// Returns the assigned player (1 or 2), nil when the usage carries
    /// no information (a shared key like Y or 6).
    @discardableResult
    func classify(keyboardUsage: UInt32, pid: Int32, name: String) -> Int? {
        guard let player = ReaperKeyMap.player(forUsage: keyboardUsage) else { return nil }
        guard playerByPID[pid] != player else { return player }
        playerByPID[pid] = player
        store?.save(playerByPID)
        NSLog("OmniEmu gun switch: %@ -> P%d (usage=0x%02x)", name, player, keyboardUsage)
        return player
    }
}
