import CoreGraphics
import Foundation
import IOSurface
import LibretroPlayerLib
import Metal
import os
import PlayerControl

/// Everything the right board of a linked game needs when the left one shows
/// both on the TV.
@MainActor
struct SideOutput {
    let sound: SoundPlaying
    let host: PlayerHostReporting
    let input = ForwardedStreamInput()
    /// The left board passes it on to the TV.
    let shaker: PadShaking
    private let sender: SideSender
    private let size: CGSize

    /// - Parameters:
    ///   - output: what the left board reads.
    ///   - size: of the TV's whole picture.
    init(output: FileHandle, size: CGSize) {
        let sender = SideSender(output: output)
        self.sender = sender
        self.size = size
        sound = SideSoundImpl(sender: sender)
        host = SideHostImpl(sender: sender)
        shaker = SidePadShakerImpl(sender: sender)
    }

    func makeScreen(cabinet: CabinetPicture?, seat: PlayerSeat) throws -> GameScreen {
        let half = seat.frame(in: CGRect(origin: .zero, size: size)).size
        return try GameScreen(
            renderer: MetalRenderer(cabinet: cabinet) { [sender] device, _ in
                try SidePictureTarget(size: half, device: device, sender: sender)
            },
            seat: seat, sharing: UnsharedLayerImpl()
        )
    }
}

/// Writes packets one after the other, whichever thread they come from.
final class SideSender: Sendable {
    private let output: FileHandle
    private let queue = DispatchQueue(label: "OmniEmuPlayer.side", qos: .userInteractive)

    init(output: FileHandle) { self.output = output }

    func send(_ packet: SidePacket) {
        // Without the left board the input ends too, and this one with it.
        queue.async { [output] in try? output.write(contentsOf: packet.data) }
    }
}

@MainActor
private final class SideSoundImpl: SoundPlaying {
    /// The left board sets it for both.
    var volume: Float = 1
    private let sender: SideSender

    init(sender: SideSender) { self.sender = sender }

    func start() {}
    func stop() {}
    func play(_ samples: [Int16], inputRate: Double) { sender.send(.sound(samples)) }
}

/// Draws into surfaces that the left board can see.
@MainActor
final class SidePictureTarget: PictureTarget {
    /// The left board still reads the last one or two.
    private static let surfaceCount = 6
    private nonisolated static let mostInFlight = 3

    let size: CGSize
    private let pictures: [(id: UInt32, texture: MTLTexture)]
    private var nextPicture = 0
    private let inFlight = OSAllocatedUnfairLock(initialState: 0)
    private let sender: SideSender

    init(size: CGSize, device: MTLDevice, sender: SideSender) throws {
        self.size = size
        self.sender = sender
        let (width, height) = (Int(size.width), Int(size.height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .renderTarget
        let properties: [String: Any] = [
            kIOSurfaceWidth as String: width, kIOSurfaceHeight as String: height, kIOSurfaceBytesPerElement as String: 4,
            kIOSurfacePixelFormat as String: UInt32(0x4247_5241), // BGRA
            // Found by its number in another process. The constant is
            // deprecated for want of privacy, and this is only a game.
            "IOSurfaceIsGlobal": true,
        ]
        pictures = (0 ..< Self.surfaceCount).compactMap { _ in
            IOSurfaceCreate(properties as CFDictionary).flatMap { surface in
                device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0)
                    .map { (IOSurfaceGetID(surface), $0) }
            }
        }
        if pictures.count < Self.surfaceCount { throw StreamPictureTarget.SetupError.noBuffers }
    }

    func resize(to size: CGSize) {}

    func next() -> PicturePlace? {
        guard inFlight.withLock({ $0 < Self.mostInFlight }) else { return nil }
        let picture = pictures[nextPicture]
        nextPicture = (nextPicture + 1) % pictures.count
        return PicturePlace(texture: picture.texture) { [inFlight, sender] in
            Self.announce(picture.id, to: sender, after: $0, counting: inFlight)
        }
    }

    /// Nonisolated, as Metal calls back on a thread of its own.
    private nonisolated static func announce(
        _ id: UInt32, to sender: SideSender, after commands: MTLCommandBuffer, counting inFlight: OSAllocatedUnfairLock<Int>
    ) {
        inFlight.withLock { $0 += 1 }
        commands.addCompletedHandler { _ in
            inFlight.withLock { $0 -= 1 }
            sender.send(.picture(id))
        }
    }
}

private struct SidePadShakerImpl: PadShaking {
    let sender: SideSender

    func shake(_ slot: Int, strength: Double) { sender.send(.shake(slot: slot, strength: strength)) }
}

/// The left board speaks for both, and only has to know of the coins.
private struct SideHostImpl: PlayerHostReporting {
    let sender: SideSender

    func report(_ report: PlayerReport) {
        if case .coins(let coins) = report { sender.send(.coins(coins)) }
    }
}
