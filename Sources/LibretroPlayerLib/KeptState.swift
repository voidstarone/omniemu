import Foundation
import PlayerControl

/// What a save state's file holds.
public struct KeptState: Equatable, Sendable {
    /// The machine, as the core wrote it.
    public var machine: Data
    /// The speedrun timer at that moment; nil in files from before there was
    /// one.
    public var timer: RunTimer?

    /// The disc in the drive; nil for a game on one, and in older files.
    public var disc: Int?

    public init(machine: Data, timer: RunTimer? = nil, disc: Int? = nil) {
        self.disc = disc
        self.machine = machine
        self.timer = timer
    }
}
