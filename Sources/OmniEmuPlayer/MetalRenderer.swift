import IOSurface
import LibretroPlayerLib
import PlayerControl
import Metal
import QuartzCore

/// Draws frames into its target, a Metal layer unless told otherwise, through the chosen filter, where the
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

    /// `CabinetCut` for the shader.
    private struct Cut {
        var width: Float
        var start: Float
        var blend: Float

        init(_ cut: CabinetCut) { (width, start, blend) = (Float(cut.width), Float(cut.start), Float(cut.blend)) }
    }

    /// A corner of a `CabinetPartPlacement` for the shader.
    private struct Corner {
        /// Its last number is the distance, by which the GPU shrinks the rest.
        var position: SIMD4<Float>
        var uv: SIMD2<Float>

        init(_ corner: CabinetPartPlacement.Corner) {
            let distance = Float(corner.distance), place = SIMD2<Float>(corner.place) * distance
            position = SIMD4(place.x, -place.y, 0, distance)
            uv = SIMD2(corner.source)
        }
    }

    var filter = PictureFilter.pixels
    /// Where the parts of the core's picture go.
    var arrangement = ScreenArrangement.whole
    /// How the player holds what is on the cabinet.
    var controls = CabinetControls()
    /// How the cabinet's coin slots are lit, by player.
    var coinSlotGlow: [CoinSlots.Glow] = []
    /// What is printed on each coin slot, above them, and on the marquee.
    private var coinPrint: MTLTexture?
    private var headingPrint: MTLTexture?
    private var marqueePrint: MTLTexture?

    let layer = CAMetalLayer()
    private let target: PictureTarget
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipelines: [PictureFilter: MTLRenderPipelineState]
    /// One texture per frame in flight: writing one the GPU still reads
    /// would tear.
    private var textures: [MTLTexture?]
    private var nextTexture = 0
    private let framing: PictureFraming
    private let cabinet: Cabinet?
    /// Copies of parts of the picture, by piece. The GPU itself waits until it
    /// is done with one before it writes the next.
    private var pieceTextures: [Int: MTLTexture] = [:]

    /// Drawn over the picture, with openings to see it through.
    private struct Cabinet {
        let framing: any CabinetFraming
        let texture: MTLTexture
        let slot: MTLTexture?
        let parts: [String: MTLTexture]
        let partPipeline: MTLRenderPipelineState
        let pipeline: MTLRenderPipelineState
        let glowPipeline: MTLRenderPipelineState
    }

    /// A cabinet without its image is left out, and the picture is as large
    /// as it fits.
    init(
        cabinet: CabinetPicture? = nil,
        makeTarget: (MTLDevice, CAMetalLayer) throws -> PictureTarget = { LayerTargetImpl(layer: $1) }
    ) throws {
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
        target = try makeTarget(device, layer)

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
        descriptor.vertexFunction = library.makeFunction(name: PictureShaders.part)
        let partPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.vertexFunction = library.makeFunction(name: "quad_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: PictureShaders.glow)
        framing = cabinet.framing
        self.cabinet = try Cabinet(
            framing: cabinet.framing, texture: texture,
            slot: cabinet.slot.flatMap { Self.texture(of: $0, device: device, queue: queue) },
            parts: cabinet.parts.compactMapValues { Self.texture(of: $0, device: device, queue: queue) },
            partPipeline: partPipeline, pipeline: pipeline,
            glowPipeline: device.makeRenderPipelineState(descriptor: descriptor)
        )
    }

    func placement(aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        framing.placement(aspectRatio: aspectRatio * arrangement.shape, in: view)
    }

    /// Nil without a cabinet, or one without coin slots.
    var coinPanel: CoinPanel? { cabinet?.framing.art.coinPanel }

    func show(coinPrint image: CGImage) { coinPrint = Self.texture(of: image, device: device, queue: queue) }

    func show(_ prints: CabinetPrints) {
        marqueePrint = prints.marquee.flatMap { Self.texture(of: $0, device: device, queue: queue) }
        headingPrint = prints.heading.flatMap { Self.texture(of: $0, device: device, queue: queue) }
    }

    /// None without a cabinet, or in one without coin slots.
    func coinSlots(aspectRatio: Double, in view: CGSize) -> [CoinSlotPlacement] {
        cabinet?.framing.coinSlots(aspectRatio: aspectRatio, in: view) ?? []
    }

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
        target.resize(to: size)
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

    /// The texture is asked for once the target has room, so that no more
    /// frames than there are textures are in flight.
    private func draw(aspectRatio: Double, texture makeTexture: () -> MTLTexture?) {
        guard let pipeline = pipelines[filter],
              let place = target.next(),
              let texture = makeTexture(),
              let commands = queue.makeCommandBuffer() else { return }
        draw(texture, aspectRatio: aspectRatio, through: pipeline, in: place, with: commands)
        commands.commit()
    }

    /// Draws a picture that `commands` finish first; the caller sends them off.
    func draw(_ picture: MTLTexture, aspectRatio: Double, with commands: MTLCommandBuffer) {
        guard let pipeline = pipelines[filter], let place = target.next() else { return }
        draw(picture, aspectRatio: aspectRatio, through: pipeline, in: place, with: commands)
    }

    private func draw(
        _ texture: MTLTexture, aspectRatio: Double, through pipeline: MTLRenderPipelineState, in place: PicturePlace,
        with commands: MTLCommandBuffer
    ) {
        let pieces = arrangement.pieces.enumerated().compactMap { index, piece in
            self.texture(of: piece, number: index, from: texture, with: commands).map { (piece, $0) }
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = place.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let size = target.size
        let picture = placement(aspectRatio: aspectRatio, in: size)
        encoder.setRenderPipelineState(pipeline)
        for (piece, texture) in pieces {
            let place = piece.placement(in: picture)
            var uniforms = Uniforms(
                center: SIMD2(place.center),
                extent: SIMD2(place.extent),
                outputSize: SIMD2(Float(place.extent.x * size.width), Float(place.extent.y * size.height)),
                lines: Float(PictureFilter.televisionLines(height: texture.height)),
                stripe: Float(max(1, (size.height / 1440).rounded()))
            )
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        if let cabinet { draw(cabinet, aspectRatio: aspectRatio, in: size, with: encoder) }
        encoder.endEncoding()
        place.show(commands)
    }

    /// The piece as a texture of its own, so that filters do not blend its edge
    /// with what is beside it.
    private func texture(
        of piece: ScreenArrangement.Piece, number: Int, from picture: MTLTexture, with commands: MTLCommandBuffer
    ) -> MTLTexture? {
        let width = Int((piece.source.width * Double(picture.width)).rounded())
        let height = Int((piece.source.height * Double(picture.height)).rounded())
        guard width != picture.width || height != picture.height else { return picture }
        guard width > 0, height > 0 else { return nil }
        if pieceTextures[number]?.width != width || pieceTextures[number]?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: picture.pixelFormat, width: width, height: height, mipmapped: false
            )
            descriptor.storageMode = .private
            pieceTextures[number] = device.makeTexture(descriptor: descriptor)
        }
        guard let copy = pieceTextures[number], let blit = commands.makeBlitCommandEncoder() else { return nil }
        let origin = MTLOrigin(
            x: Int(piece.source.minX * Double(picture.width)), y: Int(piece.source.minY * Double(picture.height)), z: 0
        )
        blit.copy(
            from: picture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: origin,
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: copy, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.endEncoding()
        return copy
    }

    private func draw(_ cabinet: Cabinet, aspectRatio: Double, in view: CGSize, with encoder: MTLRenderCommandEncoder) {
        let art = cabinet.framing.artPlacement(aspectRatio: aspectRatio, in: view)
        let frame = art.frame
        var cut = Cut(art.cut)
        var uniforms = Uniforms(
            center: SIMD2(Float(frame.midX / view.width * 2 - 1), Float(frame.midY / view.height * 2 - 1)),
            extent: SIMD2(Float(frame.width / view.width), Float(frame.height / view.height)),
            outputSize: .zero, lines: 0, stripe: 0
        )
        encoder.setRenderPipelineState(cabinet.pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&cut, length: MemoryLayout<Cut>.stride, index: 1)
        encoder.setFragmentTexture(cabinet.texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        cut = Cut(.none)
        encoder.setFragmentBytes(&cut, length: MemoryLayout<Cut>.stride, index: 1)
        let framing = cabinet.framing
        let slots = framing.coinSlots(aspectRatio: aspectRatio, in: view)
        var prints: [(MTLTexture?, PicturePlacement?)] = slots.map { (cabinet.slot, $0.picture) }
        prints += slots.map { (coinPrint, $0.lens) }
        prints.append((headingPrint, framing.coinHeading(aspectRatio: aspectRatio, in: view)))
        prints.append((marqueePrint, marqueePrint.map {
            framing.marquee(shape: Double($0.width) / Double($0.height), aspectRatio: aspectRatio, in: view)
        }))
        for case let (print?, place?) in prints {
            uniforms.center = SIMD2(place.center)
            uniforms.extent = SIMD2(place.extent)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(print, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.setRenderPipelineState(cabinet.partPipeline)
        for part in framing.parts(controls: controls, in: view) {
            guard let picture = cabinet.parts[part.picture] else { continue }
            let corners = part.corners.map(Corner.init)
            encoder.setVertexBytes(corners, length: MemoryLayout<Corner>.stride * corners.count, index: 0)
            encoder.setFragmentTexture(picture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: corners.count)
        }
        encoder.setRenderPipelineState(cabinet.glowPipeline)
        for (slot, glow) in zip(slots, coinSlotGlow) {
            guard var strength = Self.strength(of: glow) else { continue }
            uniforms.center = SIMD2(slot.lens.center)
            // The light spills over the edge.
            uniforms.extent = SIMD2(slot.lens.extent * 1.5)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentBytes(&strength, length: MemoryLayout<Float>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    /// Of the light added to a slot; nil for none.
    private static func strength(of glow: CoinSlots.Glow) -> Float? {
        switch glow {
        case .usual: nil
        case .aimed: 0.45
        case .coinFalling: 1
        }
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
