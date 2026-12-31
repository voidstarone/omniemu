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
    /// It lets one of the TV's pads shake: its slot, and how strongly.
    var onShake: ((Int, Double) -> Void)?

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
            case .shake(let slot, let strength): onShake?(slot, strength)
            }
        }
    }

    func mix(_ own: [Int16]) -> [Int16] {
        mixer.mix(own, pan: PlayerSeat.left.pan, otherPan: PlayerSeat.right.pan)
    }
}

/// Does something before each tick, such as handing the guns and pads over, so that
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
