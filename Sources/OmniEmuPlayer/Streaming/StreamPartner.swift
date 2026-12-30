import Foundation
import IOSurface
import LibretroPlayerLib

/// The right board of a linked game on the TV, as the left one sees it.
@MainActor
final class StreamPartner {
    private var reader = SidePacket.Reader()
    private var mixer = SeatMixer()
    private var surfaces: [UInt32: IOSurfaceRef] = [:]
    /// Its latest finished picture.
    private(set) var picture: IOSurfaceRef?
    /// Told how many it took so far.
    var onCoins: ((Int) -> Void)?

    func read(_ data: Data) {
        for packet in reader.read(data) {
            switch packet {
            case .picture(let id):
                if surfaces[id] == nil {
                    surfaces[id] = IOSurfaceLookup(id)
                    if surfaces[id] == nil { NSLog("OmniEmuPlayer: cannot see the other board's picture") }
                }
                picture = surfaces[id] ?? picture
            case .sound(let samples): mixer.add(samples)
            case .coins(let coins): onCoins?(coins)
            }
        }
    }

    func mix(_ own: [Int16]) -> [Int16] {
        mixer.mix(own, pan: PlayerSeat.left.pan, otherPan: PlayerSeat.right.pan)
    }
}

/// Guns plugged into the TV, by slot, see `StreamSending.takeGuns`.
@MainActor
protocol StreamedGunSource: AnyObject {
    func takeGuns() -> [Int: StreamedGun]
}

/// Reads the TV's guns once a frame, for both boards.
@MainActor
final class SharedStreamGuns: StreamedGunSource {
    private let connection: StreamSending
    private var latest: [Int: StreamedGun] = [:]

    init(connection: StreamSending) { self.connection = connection }

    func read(for follower: PlayerFollowing?) {
        let guns = connection.takeGuns()
        if guns != latest { follower?.send(.guns(guns.values.sorted { $0.slot < $1.slot })) }
        latest = guns
    }

    func takeGuns() -> [Int: StreamedGun] { latest }
}

/// The same as the right board hears of them.
@MainActor
final class ForwardedStreamGuns: StreamedGunSource {
    private var latest: [Int: StreamedGun] = [:]

    func take(_ guns: [StreamedGun]) { latest = Dictionary(guns.map { ($0.slot, $0) }) { $1 } }
    func takeGuns() -> [Int: StreamedGun] { latest }
}

/// Does something before each tick, such as handing the guns over, so that
/// both boards run the frame with the same.
@MainActor
final class PreparedClock: FrameClock {
    private let clock: FrameClock
    private let prepare: () -> Void

    init(clock: FrameClock, prepare: @escaping () -> Void) {
        self.clock = clock
        self.prepare = prepare
    }

    func start(framesPerSecond: @escaping () -> Double, onTick: @escaping (_ frames: Int, _ speed: Double) -> Void) {
        clock.start(framesPerSecond: framesPerSecond) { [prepare] in
            prepare()
            onTick($0, $1)
        }
    }

    func stop() { clock.stop() }
    func move(to display: UInt32?) { clock.move(to: display) }
}
