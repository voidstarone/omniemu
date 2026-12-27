import IOSurface
import LibretroPlayerLib
import Metal
import QuartzCore

/// Draws frames into a Metal layer, scaled to fit with black bars. Pixels
/// keep hard edges, blended only where one straddles two screen pixels, so
/// they look even at scales that are not whole numbers.
@MainActor
final class MetalRenderer {
    enum SetupError: LocalizedError {
        case noDevice

        var errorDescription: String? { "this Mac has no usable Metal device" }
    }

    /// Compiled at launch, which spares the build the Metal toolchain.
    private static let shaders = """
        #include <metal_stdlib>
        using namespace metal;

        struct Vertex { float4 position [[position]]; float2 uv; };

        vertex Vertex quad_vertex(uint id [[vertex_id]], constant float2 &extent [[buffer(0)]]) {
            float2 corner = float2(id & 1, id >> 1);
            Vertex out;
            out.position = float4((corner * 2 - 1) * extent * float2(1, -1), 0, 1);
            out.uv = corner;
            return out;
        }

        fragment float4 quad_fragment(Vertex in [[stage_in]], texture2d<float> image [[texture(0)]]) {
            constexpr sampler linear(filter::linear, address::clamp_to_edge);
            float2 size = float2(image.get_width(), image.get_height());
            float2 pixel = in.uv * size;
            float2 seam = floor(pixel + 0.5);
            float2 texel = seam + clamp((pixel - seam) / max(fwidth(pixel), 1e-5), -0.5, 0.5);
            return image.sample(linear, texel / size);
        }
        """

    let layer = CAMetalLayer()
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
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

        let library = try device.makeLibrary(source: Self.shaders, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "quad_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "quad_fragment")
        descriptor.colorAttachments[0].pixelFormat = layer.pixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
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
        guard let drawable = layer.nextDrawable(),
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
        var extent = SIMD2<Float>(covered)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&extent, length: MemoryLayout.size(ofValue: extent), index: 0)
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
