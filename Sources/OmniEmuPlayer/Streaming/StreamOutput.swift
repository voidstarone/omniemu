import Clocks
import CoreGraphics
import Foundation
import LibretroPlayerLib
import PlayerControl
import QuartzCore

/// Everything a game needs to play on the TV.
@MainActor
final class StreamOutput {
    static let size = CGSize(width: 1920, height: 1080)
    private static let framesPerSecond = 60
    private static let bitsPerSecond = 15_000_000
    /// How long the game waits for the TV before it ends.
    private static let patience = Duration.seconds(60)
    private static let gunGoneAfter = 0.4
    /// Longer, as others would be handed the pads left over.
    private static let padGoneAfter = 2.0

    let sound: SoundPlaying
    let clock: FrameClock
    private let partner: StreamPartner?
    /// The guns and pads plugged into the TV.
    let input: StreamedGunSource & StreamedPadSource
    /// Of those pads.
    let shaker: PadShaking
    private let tvCamera: StreamedCamera
    private let connection: StreamConnectionImpl
    private let encoder: FrameEncoding
    private let uptime: UptimeClock

    /// - Parameters:
    ///   - partner: the other board of a linked game.
    ///   - follower: the player that runs it, once started.
    init(to destination: StreamDestination, partner: StreamPartner?, uptime: UptimeClock, follower: @escaping () -> PlayerFollowing?) throws {
        self.uptime = uptime
        self.partner = partner
        let guns = StreamedReports<StreamedGun>(clock: uptime, absence: Self.gunGoneAfter)
        let pads = StreamedReports<StreamedPad>(clock: uptime, absence: Self.padGoneAfter)
        let tvCamera = StreamedCamera(clock: uptime)
        self.tvCamera = tvCamera
        let shakes = PadShakes()
        let connection = try StreamConnectionImpl(
            to: destination, size: Self.size, clock: uptime, listeners: [guns, pads, tvCamera], requesters: [tvCamera, shakes]
        )
        self.connection = connection
        let shaker = StreamPadShaker(shakes: shakes, tv: connection)
        self.shaker = shaker
        partner?.onShake = { shaker.shake($0, strength: $1) }
        encoder = try FrameEncoderImpl(
            size: Self.size, framesPerSecond: Self.framesPerSecond, bitsPerSecond: Self.bitsPerSecond
        ) { [weak connection] frame in
            if let frame { connection?.send(frame) } else { connection?.releaseFrame() }
        }
        sound = StreamSoundImpl(connection: connection, partner: partner)
        let input = SharedStreamInput(guns: guns, pads: pads) { follower()?.send(.tvInput($0)) }
        self.input = input
        clock = PreparedClock(clock: StreamClockImpl(refreshesPerSecond: Self.framesPerSecond, clock: uptime)) { input.read() }
    }

    /// - Parameter duplicate: gets the TV's whole picture, too.
    func makeScreen(cabinet: CabinetPicture?, seat: PlayerSeat, duplicate: PictureDuplicating) throws -> GameScreen {
        try GameScreen(
            renderer: MetalRenderer(cabinet: cabinet) { [encoder, connection, partner, uptime] device, _ in
                let whole = DuplicatedPictureTarget(
                    target: try StreamPictureTarget(size: Self.size, device: device, encoder: encoder, connection: connection, clock: uptime),
                    duplicate: duplicate
                )
                guard let partner else { return whole }
                return try JoinedPictureTarget(
                    whole: whole, partner: partner, device: device, mostInFlight: StreamConnectionImpl.mostFramesUnderWay
                )
            },
            seat: seat, sharing: UnsharedLayerImpl()
        )
    }

    /// The TV's camera, or this one while it has none.
    func camera(or macCamera: CameraLooking) -> CameraLooking {
        NearestCamera(tv: tvCamera, tvCamera: TVCamera(tv: tvCamera), macCamera: macCamera)
    }

    /// Holds the game while the TV is not there. Returns when it is over.
    func listen(_ tell: (HostMessage) -> Void) async {
        tell(.view(PlayerViewport(width: Self.size.width, height: Self.size.height, scale: 1, display: nil)))
        tell(.held(true))
        connection.start()
        var isTVThere = false, isPaused = false
        var waiting: Task<Void, Never>? = giveUpLater()
        for await event in connection.events {
            switch event {
            case .tvIsThere:
                waiting?.cancel()
                waiting = nil
                encoder.requestKeyFrame()
                isTVThere = true
                tell(.held(isPaused))
            case .paused(let paused):
                isPaused = paused
                tell(.held(paused || !isTVThere))
            case .tvIsGone:
                isTVThere = false
                tell(.held(true))
                waiting = giveUpLater()
            case .needsKeyFrame: encoder.requestKeyFrame()
            case .quit: return
            }
        }
    }

    func end() { connection.end() }

    private func giveUpLater() -> Task<Void, Never> {
        Task { [connection] in
            try? await Task.sleep(for: Self.patience)
            if !Task.isCancelled { connection.end() }
        }
    }
}

/// No other process shows the layer.
@MainActor
final class UnsharedLayerImpl: LayerSharing {
    func share(_ layer: CALayer) -> UInt32? { 0 }
}
