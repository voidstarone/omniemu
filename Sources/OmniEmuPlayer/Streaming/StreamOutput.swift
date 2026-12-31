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

    let sound: SoundPlaying
    let clock: FrameClock
    private let partner: StreamPartner?
    private let guns: SharedStreamGuns
    private let connection: StreamConnectionImpl
    private let encoder: FrameEncoding
    private let uptime: UptimeClock

    /// - Parameters:
    ///   - partner: the other board of a linked game.
    ///   - follower: the player that runs it, once started.
    init(to destination: StreamDestination, partner: StreamPartner?, uptime: UptimeClock, follower: @escaping () -> PlayerFollowing?) throws {
        self.uptime = uptime
        self.partner = partner
        let connection = try StreamConnectionImpl(to: destination, size: Self.size, clock: uptime)
        self.connection = connection
        encoder = try FrameEncoderImpl(
            size: Self.size, framesPerSecond: Self.framesPerSecond, bitsPerSecond: Self.bitsPerSecond
        ) { [weak connection] frame in
            if let frame { connection?.send(frame) } else { connection?.releaseFrame() }
        }
        sound = StreamSoundImpl(connection: connection, partner: partner)
        let guns = SharedStreamGuns(connection: connection)
        self.guns = guns
        clock = PreparedClock(clock: StreamClockImpl(refreshesPerSecond: Self.framesPerSecond, clock: uptime)) { guns.read(for: follower()) }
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

    /// The TV's own guns.
    func guns(layouts: [Int: GunButtonLayout]) -> GunReading { StreamGunsImpl(source: guns, layouts: layouts) }

    /// The TV's camera, or this one while it has none.
    func camera(or macCamera: CameraLooking) -> CameraLooking {
        NearestCamera(tv: connection, tvCamera: TVCamera(tv: connection), macCamera: macCamera)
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
