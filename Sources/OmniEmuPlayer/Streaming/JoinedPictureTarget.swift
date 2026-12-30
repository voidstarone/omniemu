import IOSurface
import Metal

/// Puts the pictures of two linked boards beside each other into one for the
/// TV. The own one is drawn, the other's is there already.
@MainActor
final class JoinedPictureTarget: PictureTarget {
    /// The own half.
    let size: CGSize
    private let whole: PictureTarget
    private let partner: StreamPartner
    private let device: MTLDevice
    private let halves: [MTLTexture]
    private var nextPicture = 0

    /// - Parameter mostInFlight: pictures `whole` has room for at a time.
    init(whole: PictureTarget, partner: StreamPartner, device: MTLDevice, mostInFlight: Int) throws {
        self.whole = whole
        self.partner = partner
        self.device = device
        size = CGSize(width: whole.size.width / 2, height: whole.size.height)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false
        )
        descriptor.usage = .renderTarget
        descriptor.storageMode = .private
        halves = (0 ... mostInFlight).compactMap { _ in device.makeTexture(descriptor: descriptor) }
        if halves.count <= mostInFlight { throw StreamPictureTarget.SetupError.noBuffers }
    }

    func resize(to size: CGSize) {}

    func next() -> PicturePlace? {
        guard let place = whole.next() else { return nil }
        let half = halves[nextPicture]
        nextPicture = (nextPicture + 1) % halves.count
        return PicturePlace(texture: half) { [self] commands in
            join(half, into: place.texture, with: commands)
            place.show(commands)
        }
    }

    private func join(_ half: MTLTexture, into whole: MTLTexture, with commands: MTLCommandBuffer) {
        guard let blit = commands.makeBlitCommandEncoder() else { return }
        let area = MTLSize(width: half.width, height: half.height, depth: 1)
        // Until the other board has drawn something, both show this one.
        for (texture, x) in [(half, 0), (partnerTexture(like: half) ?? half, half.width)] {
            blit.copy(
                from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: area,
                to: whole, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: x, y: 0, z: 0)
            )
        }
        blit.endEncoding()
    }

    private func partnerTexture(like half: MTLTexture) -> MTLTexture? {
        guard let surface = partner.picture, IOSurfaceGetWidth(surface) == half.width,
              IOSurfaceGetHeight(surface) == half.height else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: half.width, height: half.height, mipmapped: false
        )
        return device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0)
    }
}
