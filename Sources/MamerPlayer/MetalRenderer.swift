import IOSurface
import LibretroPlayerLib
import Metal
import QuartzCore

/// Draws frames into a Metal layer through the chosen filter, scaled to fit
/// with black bars.
@MainActor
final class MetalRenderer {
    enum SetupError: LocalizedError {
        case noDevice

        var errorDescription: String? { "this Mac has no usable Metal device" }
    }

    private struct Uniforms {
        /// The part of the screen the picture covers.
        var extent: SIMD2<Float>
        /// Its size on the screen, in pixels.
        var outputSize: SIMD2<Float>
        /// The lines a television would have shown.
        var lines: Float
        /// Screen pixels per stripe of a tube's colour mask.
        var stripe: Float
    }

    var filter = PictureFilter.pixels

    let layer = CAMetalLayer()
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipelines: [PictureFilter: MTLRenderPipelineState]
    /// One texture per frame in flight: writing one the GPU still reads
    /// would tear.
    private var textures: [MTLTexture?]
    private var nextTexture = 0

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw SetupError.noDevice
        }
        self.device = device
        self.queue = queue
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = true
        // `nextDrawable` blocks once all drawables are in use, so no more
        // than this many frames are ever in flight.
        layer.maximumDrawableCount = 3
        textures = Array(repeating: nil, count: layer.maximumDrawableCount + 1)

        let library = try device.makeLibrary(source: PictureShaders.source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "quad_vertex")
        descriptor.colorAttachments[0].pixelFormat = layer.pixelFormat
        pipelines = try Dictionary(uniqueKeysWithValues: PictureFilter.allCases.map { filter in
            descriptor.fragmentFunction = library.makeFunction(name: PictureShaders.function(for: filter))
            return try (filter, device.makeRenderPipelineState(descriptor: descriptor))
        })
    }

    func resize(to size: CGSize, scale: CGFloat) {
        guard size.width > 0, size.height > 0 else { return }
        layer.contentsScale = scale
        layer.drawableSize = size
    }

    func draw(_ frame: VideoFrame, aspectRatio: Double) {
        guard frame.width > 0 else { return }
        draw(aspectRatio: aspectRatio) { upload(frame) }
    }

    /// Draws a picture that is already on the GPU.
    func draw(_ surface: IOSurfaceRef, aspectRatio: Double) {
        draw(aspectRatio: aspectRatio) {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: IOSurfaceGetWidth(surface),
                height: IOSurfaceGetHeight(surface),
                mipmapped: false
            )
            return device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0)
        }
    }

    /// The texture is asked for once a drawable is free, so that no more
    /// frames than there are textures are in flight.
    private func draw(aspectRatio: Double, texture makeTexture: () -> MTLTexture?) {
        guard let pipeline = pipelines[filter],
              let drawable = layer.nextDrawable(),
              let texture = makeTexture(),
              let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let size = layer.drawableSize
        let covered = PictureFit.extent(aspectRatio: aspectRatio, width: size.width, height: size.height)
        var uniforms = Uniforms(
            extent: SIMD2(covered),
            outputSize: SIMD2(Float(covered.x * size.width), Float(covered.y * size.height)),
            lines: Float(PictureFilter.televisionLines(height: texture.height)),
            stripe: Float(max(1, (size.height / 1440).rounded()))
        )
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private func upload(_ frame: VideoFrame) -> MTLTexture? {
        let slot = nextTexture
        nextTexture = (nextTexture + 1) % textures.count
        if textures[slot]?.width != frame.width || textures[slot]?.height != frame.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: frame.width,
                height: frame.height,
                mipmapped: false
            )
            textures[slot] = device.makeTexture(descriptor: descriptor)
        }
        guard let texture = textures[slot] else { return nil }
        frame.pixels.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake2D(0, 0, frame.width, frame.height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: frame.width * 4
            )
        }
        return texture
    }
}
