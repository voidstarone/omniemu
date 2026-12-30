import CoreGraphics
import Foundation
import LibretroPlayerLib
import PlayerControl
import QuartzCore

/// Everything a game needs to play on the TV, without a window on the Mac.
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

    /// - Parameters:
    ///   - partner: the other board of a linked game.
    ///   - follower: the player that runs it, once started.
    init(to destination: StreamDestination, partner: StreamPartner?, follower: @escaping () -> PlayerFollowing?) throws {
        self.partner = partner
        let connection = try StreamConnectionImpl(to: destination, size: Self.size)
        self.connection = connection
        encoder = try FrameEncoderImpl(
            size: Self.size, framesPerSecond: Self.framesPerSecond, bitsPerSecond: Self.bitsPerSecond
        ) { [weak connection] frame in
            if let frame { connection?.send(frame) } else { connection?.releaseFrame() }
        }
        sound = StreamSoundImpl(connection: connection, partner: partner)
        let guns = SharedStreamGuns(connection: connection)
        self.guns = guns
        clock = PreparedClock(clock: StreamClockImpl(refreshesPerSecond: Self.framesPerSecond)) { guns.read(for: follower()) }
    }

    func makeScreen(cabinet: CabinetPicture?, seat: PlayerSeat) throws -> GameScreen {
        try GameScreen(
            renderer: MetalRenderer(cabinet: cabinet) { [encoder, connection, partner] device, _ in
                let whole = try StreamPictureTarget(size: Self.size, device: device, encoder: encoder, connection: connection)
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

/// Tells OmniEmu, which has no window to show here, what the TV's menu over
/// the game needs, the coins, and why a game does not start.
struct StreamHostImpl: PlayerHostReporting {
    let omniEmu: PlayerHostReporting

    func report(_ report: PlayerReport) {
        switch report {
        case .started, .states, .canUseStates, .devices, .coins, .failed: omniEmu.report(report)
        case .layer, .timer, .runHold, .disc: break
        }
    }
}

/// No other process shows the layer.
@MainActor
final class UnsharedLayerImpl: LayerSharing {
    func share(_ layer: CALayer) -> UInt32? { 0 }
}
