import Foundation

/// The console's disc drive, for a disc to be changed while the game runs.
public protocol DiscDriving: AnyObject {
    func open()
    /// Puts another disc into the open drive. False when that cannot be read;
    /// the old one stays then.
    func replaceDisc(with file: URL) -> Bool
    func close()
}

/// The discs of the running game, and the one in the drive.
@MainActor
public final class DiscChanger {
    public struct UnreadableDisc: Error {}

    /// Games notice an open drive only when they look for it.
    static let openFrames = 60

    /// By number.
    public var discs: [Int] { files.keys.sorted() }
    public private(set) var current: Int
    /// Another disc is in the drive.
    public var onChange: ((_ disc: Int) -> Void)?
    public var onFailure: ((_ disc: Int) -> Void)?

    private let drive: DiscDriving
    private let files: [Int: URL]
    /// The disc to come once the drive was open long enough.
    private var next: (disc: Int, frames: Int)?

    /// Nil for a game on one disc, or a core that cannot change them.
    public init?(drive: DiscDriving?, files: [Int: URL], current: Int) {
        guard let drive, files.count > 1, files[current] != nil else { return nil }
        self.drive = drive
        self.files = files
        self.current = current
    }

    /// Changes the disc as a player at the console would.
    public func insert(_ disc: Int) {
        guard files[disc] != nil, disc != (next?.disc ?? current) else { return }
        drive.open()
        next = (disc, Self.openFrames)
    }

    /// Call after every frame.
    public func frameRan() {
        guard let next else { return }
        self.next?.frames -= 1
        if next.frames <= 1 { settle() }
    }

    /// Ends a change that is under way at once, as a save state must not have
    /// the drive open.
    public func settle() {
        guard let next else { return }
        do { try change(to: next.disc) } catch { onFailure?(next.disc) }
    }

    /// Has a disc in the drive at once, for a state made with it.
    public func have(_ disc: Int) throws {
        guard disc != current || next != nil else { return }
        drive.open()
        try change(to: disc)
    }

    /// The drive is open; it is closed again in any case.
    private func change(to disc: Int) throws {
        next = nil
        defer { drive.close() }
        guard disc != current else { return }
        guard let file = files[disc], drive.replaceDisc(with: file) else { throw UnreadableDisc() }
        current = disc
        onChange?(disc)
    }
}
