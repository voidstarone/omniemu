import IOSurface
import LibretroPlayerLib
import PlayerControl
import Metal
import QuartzCore

/// Draws frames into a Metal layer through the chosen filter, where the
/// framing puts them, and the cabinet around them if there is one.
@MainActor
final class MetalRenderer {
    enum SetupError: LocalizedError {
        case noDevice

        var errorDescription: String? { "this Mac has no usable Metal device" }
    }

    private struct Uniforms {
        /// Where the picture is and how much of the view it covers.
        var center: SIMD2<Float>
        var extent: SIMD2<Float>
        /// Its size on the screen, in pixels.
        var outputSize: SIMD2<Float>
        /// The lines a television would have shown.
        var lines: Float
        /// Screen pixels per stripe of a tube's colour mask.
        var stripe: Float
    }

    var filter = PictureFilter.pixels
    /// Lights the cabinet's coin button up.
    var isCoinButtonLit = false

    let layer = CAMetalLayer()
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipelines: [PictureFilter: MTLRenderPipelineState]
    /// One texture per frame in flight: writing one the GPU still reads
    /// would tear.
    private var textures: [MTLTexture?]
    private var nextTexture = 0
    private let framing: PictureFraming
    private let cabinet: Cabinet?

    /// Drawn over the picture, with openings to see it through.
    private struct Cabinet {
        let framing: CabinetFramingImpl
        let texture: MTLTexture
        let pipeline: MTLRenderPipelineState
        let glowPipeline: MTLRenderPipelineState
    }

    /// A cabinet without its image is left out, and the picture is as large
    /// as it fits.
    init(cabinet: (framing: CabinetFramingImpl, image: CGImage)? = nil) throws {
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
        guard let cabinet, let texture = Self.texture(of: cabinet.image, device: device, queue: queue) else {
            self.cabinet = nil
            framing = WholeViewFramingImpl()
            return
        }
        descriptor.fragmentFunction = library.makeFunction(name: PictureShaders.cabinet)
        if let target = descriptor.colorAttachments[0] {
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            target.sourceAlphaBlendFactor = .one
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: PictureShaders.glow)
        framing = cabinet.framing
        self.cabinet = try Cabinet(
            framing: cabinet.framing, texture: texture, pipeline: pipeline,
            glowPipeline: device.makeRenderPipelineState(descriptor: descriptor)
        )
    }

    func placement(aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        framing.placement(aspectRatio: aspectRatio, in: view)
    }

    /// Nil without a cabinet, or one without a button.
    func coinTarget(in view: CGSize) -> PicturePlacement? { cabinet?.framing.coinTarget(in: view) }

    /// With smaller versions of itself, so that it stays smooth when shrunk.
    private static func texture(of image: CGImage, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        let (width, height) = (image.width, image.height)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true
        )
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data, let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeBlitCommandEncoder() else { return nil }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4
        )
        encoder.generateMipmaps(for: texture)
        encoder.endEncoding()
        commands.commit()
        return texture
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
        let place = framing.placement(aspectRatio: aspectRatio, in: size)
        var uniforms = Uniforms(
            center: SIMD2(place.center),
            extent: SIMD2(place.extent),
            outputSize: SIMD2(Float(place.extent.x * size.width), Float(place.extent.y * size.height)),
            lines: Float(PictureFilter.televisionLines(height: texture.height)),
            stripe: Float(max(1, (size.height / 1440).rounded()))
        )
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        if let cabinet { draw(cabinet, in: size, with: encoder) }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private func draw(_ cabinet: Cabinet, in view: CGSize, with encoder: MTLRenderCommandEncoder) {
        let frame = cabinet.framing.artFrame(in: view)
        var uniforms = Uniforms(
            center: SIMD2(Float(frame.midX / view.width * 2 - 1), Float(frame.midY / view.height * 2 - 1)),
            extent: SIMD2(Float(frame.width / view.width), Float(frame.height / view.height)),
            outputSize: .zero, lines: 0, stripe: 0
        )
        encoder.setRenderPipelineState(cabinet.pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(cabinet.texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        guard isCoinButtonLit, let button = cabinet.framing.coinButton(in: view) else { return }
        uniforms.center = SIMD2(button.center)
        // The light spills over the edge.
        uniforms.extent = SIMD2(button.extent * 1.5)
        encoder.setRenderPipelineState(cabinet.glowPipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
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
