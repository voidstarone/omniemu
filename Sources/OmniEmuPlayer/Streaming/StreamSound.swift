import LibretroPlayerLib

/// Sends the game's sound to the TV instead of the Mac's speakers.
@MainActor
final class StreamSoundImpl: SoundPlaying {
    private static let sampleRate = 48_000.0

    /// The Mac and the TV count time a little differently, so the pitch is
    /// nudged, inaudibly, to keep this much waiting there.
    private static let wantedMilliseconds = 30.0
    private static let mostNudge = 0.004
    /// How much a new figure counts: one alone says little, as sound comes
    /// a game frame at a time.
    private static let weight = 0.02

    var volume: Float = 1
    private var waiting = wantedMilliseconds
    private let connection: StreamSending
    private var resampler = SoundResampler(outputRate: sampleRate)

    private let partner: StreamPartner?

    /// - Parameter partner: the other board of a linked game, heard too.
    init(connection: StreamSending, partner: StreamPartner?) {
        self.connection = connection
        self.partner = partner
    }

    func start() {}
    func stop() {}

    func play(_ samples: [Int16], inputRate: Double) {
        if let now = connection.waitingSound { waiting += (Double(now) - waiting) * Self.weight }
        let excess = min(max((waiting - Self.wantedMilliseconds) / Self.wantedMilliseconds, -1), 1)
        let rate = inputRate * (1 + excess * Self.mostNudge)
        connection.send(sound: resampler.resample(partner?.mix(samples) ?? samples, inputRate: rate, volume: volume))
    }
}
