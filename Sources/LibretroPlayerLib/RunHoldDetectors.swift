import PlayerControl

/// What can be seen of the game at one moment.
struct GameLook {
    var picture: PictureSample?
    /// By any player.
    var isStartHeld = false
    /// Nil where the core does not tell.
    var disc: DiscActivity?
}

/// Notices one thing the timer can wait for.
protocol RunHoldDetecting {
    var hold: RunHold { get }
    /// Whether it needs `GameLook.disc`, which costs most to find out.
    var needsDisc: Bool { get }
    /// How many looks ago it began; nil while it is not going on.
    mutating func look(at game: GameLook) -> Int?
}

/// Takes a picture that stands still soon after Start was pressed for a pause
/// screen, until Start is pressed again or the picture moves. One with much
/// moving in it goes unnoticed.
struct PauseScreenDetector: RunHoldDetecting {
    /// A blinking word changes less than this.
    private static let stillness = 0.02
    /// Looks after Start in which the picture has to come to rest.
    private static let patience = 15
    /// Looks it has to stand still for.
    private static let proof = 5

    let hold = RunHold.gamePause
    let needsDisc = false
    private var last: PictureSample?
    private var wasStartHeld = false
    private var looksSinceStart: Int?
    private var stillLooks = 0
    private var isPaused = false

    mutating func look(at game: GameLook) -> Int? {
        let isStill = game.picture.flatMap { now in last.map { now.difference(from: $0) < Self.stillness } } ?? false
        last = game.picture
        let isPressed = game.isStartHeld && !wasStartHeld
        wasStartHeld = game.isStartHeld
        if isPaused {
            if isPressed || !isStill { isPaused = false }
            return isPaused ? 0 : nil
        }
        if isPressed {
            looksSinceStart = 0
            stillLooks = 0
            return nil
        }
        guard let looks = looksSinceStart else { return nil }
        stillLooks = isStill ? stillLooks + 1 : 0
        looksSinceStart = looks < Self.patience ? looks + 1 : nil
        guard stillLooks >= Self.proof else { return nil }
        looksSinceStart = nil
        isPaused = true
        return stillLooks
    }
}

/// Bridges the short rests between two bits of work, and takes a single bit
/// for nothing.
private struct Streak {
    private static let longestRest = 2

    private var length = 0
    private var rest = 0

    mutating func add(_ works: Bool) -> Int? {
        if works {
            length += 1 + rest
            rest = 0
        } else if length > 0 {
            rest += 1
            if rest > Self.longestRest { (length, rest) = (0, 0) }
        }
        return length >= 2 ? length - 1 : nil
    }
}

/// Takes the drive reading data for loading, unless that is a film. Games that
/// read on while they are played seem to load all the time.
struct LoadingDetector: RunHoldDetecting {
    let hold = RunHold.loading
    let needsDisc = true
    private var streak = Streak()
    private var film = FilmDetector()

    mutating func look(at game: GameLook) -> Int? {
        guard film.look(at: game) == nil else {
            streak = Streak()
            return nil
        }
        return streak.add(game.disc?.readsData ?? false)
    }
}

/// Notices films by the decoder at work. Scenes the game draws itself are not
/// told from play.
struct FilmDetector: RunHoldDetecting {
    let hold = RunHold.film
    let needsDisc = true
    private var streak = Streak()
    private var last: UInt64?

    mutating func look(at game: GameLook) -> Int? {
        defer { last = game.disc?.filmDecoder }
        guard let now = game.disc?.filmDecoder, let last else { return streak.add(false) }
        return streak.add(now != last)
    }
}
