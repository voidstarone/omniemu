import Foundation
import PlayerControl

/// Where to look at the running game.
protocol GameLooking: AnyObject {
    func look(withDisc needsDisc: Bool) -> GameLook
}

/// Tells while the game runs whether the timer has to wait, and whether a film
/// plays.
@MainActor
public final class RunWatch {
    /// Ten looks a second are enough, and cost little.
    static let framesPerLook = 6

    /// What can be noticed in this game.
    public var noticed: [RunHold] { detectors.map(\.hold) }
    /// What the timer waits for now.
    public private(set) var current: RunHold?
    public var chosen: Set<RunHold> {
        didSet { if chosen != oldValue { startAfresh() } }
    }
    /// Somebody wants to know of films, whatever the timer waits for.
    public var looksForFilms = false {
        didSet { if looksForFilms != oldValue { startAfresh() } }
    }
    /// Only known while films are looked for.
    public private(set) var isFilmPlaying = false
    private var wanted: Set<RunHold> { looksForFilms ? chosen.union([.film]) : chosen }
    private let game: GameLooking
    private let detectorsAtStart: [any RunHoldDetecting]
    private var detectors: [any RunHoldDetecting]
    private var frames = 0

    /// - Parameter hasStart: the game is played on a pad with that button.
    public convenience init(session: LibretroSession, hasStart: Bool, disc: DiscActivityKind?, chosen: Set<RunHold>) {
        let onPad: [any RunHoldDetecting] = hasStart ? [PauseScreenDetector()] : []
        let onDisc: [any RunHoldDetecting] = disc == nil ? [] : [LoadingDetector(), FilmDetector()]
        self.init(game: SessionLook(session: session, reader: disc?.reader), detectors: onPad + onDisc, chosen: chosen)
    }

    init(game: GameLooking, detectors: [any RunHoldDetecting], chosen: Set<RunHold>) {
        self.game = game
        self.chosen = chosen
        detectorsAtStart = detectors
        self.detectors = detectors
    }

    /// Forgets what was seen, as when a state was loaded.
    public func startAfresh() {
        detectors = detectorsAtStart
        current = nil
        isFilmPlaying = false
        frames = 0
    }

    /// Call after every frame. Returns how many frames ago a wait began that
    /// was only noticed now, else zero.
    public func frameRan() -> Int {
        let wanted = wanted
        guard detectors.contains(where: { wanted.contains($0.hold) }) else { return 0 }
        frames += 1
        guard frames >= Self.framesPerLook else { return 0 }
        frames = 0
        let look = game.look(withDisc: detectors.contains { $0.needsDisc && wanted.contains($0.hold) })
        var found: (hold: RunHold, looksAgo: Int)?
        var isFilmPlaying = false
        for index in detectors.indices where wanted.contains(detectors[index].hold) {
            let looksAgo = detectors[index].look(at: look), hold = detectors[index].hold
            if hold == .film { isFilmPlaying = looksAgo != nil }
            if let looksAgo, found == nil, chosen.contains(hold) { found = (hold, looksAgo) }
        }
        self.isFilmPlaying = looksForFilms && isFilmPlaying
        let isNew = current == nil
        current = found?.hold
        return isNew ? (found?.looksAgo ?? 0) * Self.framesPerLook : 0
    }
}

private final class SessionLook: GameLooking {
    private let session: LibretroSession
    private let reader: DiscActivityReading?

    init(session: LibretroSession, reader: DiscActivityReading?) {
        self.session = session
        self.reader = reader
    }

    func look(withDisc needsDisc: Bool) -> GameLook {
        GameLook(
            picture: session.hardwareFrame.map { PictureSample($0) } ?? PictureSample(session.frame),
            isStartHeld: session.joypads.contains { $0[.start] },
            disc: needsDisc ? reader.flatMap { reader in session.withState { reader.activity(in: $0) } ?? nil } : nil
        )
    }
}
