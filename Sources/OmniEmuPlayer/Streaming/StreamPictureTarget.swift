import Clocks
import CoreVideo
import Metal
import QuartzCore

/// Hands pictures to the encoder without copying them, for the TV.
@MainActor
final class StreamPictureTarget: PictureTarget {
    enum SetupError: LocalizedError {
        case noBuffers

        var errorDescription: String? { "cannot make pictures for the TV" }
    }

    let size: CGSize
    private let device: MTLDevice
    private let encoder: FrameEncoding
    private let connection: StreamSending
    private let pool: CVPixelBufferPool
    private let clock: UptimeClock

    init(size: CGSize, device: MTLDevice, encoder: FrameEncoding, connection: StreamSending, clock: UptimeClock) throws {
        let attributes: [CFString: Any] = [
            kCVPixelBufferWidthKey: Int(size.width), kCVPixelBufferHeightKey: Int(size.height),
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](), kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        guard let pool else { throw SetupError.noBuffers }
        self.size = size
        self.device = device
        self.encoder = encoder
        self.connection = connection
        self.pool = pool
        self.clock = clock
    }

    /// The TV's picture does not depend on any window.
    func resize(to size: CGSize) {}

    func next() -> PicturePlace? {
        // A picture left out here costs one frame; one that has to wait
        // would delay all that follow.
        guard connection.reserveFrame() else { return nil }
        guard let picture = makePicture() else {
            connection.releaseFrame()
            return nil
        }
        return PicturePlace(texture: picture.texture) { [encoder, clock] in
            Self.encode(picture.buffer, with: encoder, after: $0, drawnAt: clock.now)
        }
    }

    private func makePicture() -> (buffer: PictureBuffer, texture: MTLTexture)? {
        var pixels: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixels)
        guard let pixels, let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue() else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        return device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0)
            .map { (PictureBuffer(pixels: pixels), $0) }
    }

    /// Nonisolated, as Metal calls back on a thread of its own.
    private nonisolated static func encode(
        _ picture: PictureBuffer, with encoder: FrameEncoding, after commands: MTLCommandBuffer, drawnAt: Double
    ) {
        commands.addCompletedHandler { _ in encoder.encode(picture, drawnAt: drawnAt) }
    }
}
