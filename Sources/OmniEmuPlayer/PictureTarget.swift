import Metal
import QuartzCore

/// Where finished pictures go.
@MainActor
protocol PictureTarget: AnyObject {
    /// In pixels.
    var size: CGSize { get }
    func resize(to size: CGSize)
    /// Room for the next picture; nil when there is none right now.
    func next() -> PicturePlace?
}

/// Room for one picture.
@MainActor
struct PicturePlace {
    let texture: MTLTexture
    /// Called with the commands that draw it, before they are sent off.
    let show: (MTLCommandBuffer) -> Void
}

/// Shows pictures in a Metal layer.
@MainActor
final class LayerTargetImpl: PictureTarget {
    private let layer: CAMetalLayer

    init(layer: CAMetalLayer) { self.layer = layer }

    var size: CGSize { layer.drawableSize }
    func resize(to size: CGSize) { layer.drawableSize = size }

    func next() -> PicturePlace? {
        layer.nextDrawable().map { drawable in PicturePlace(texture: drawable.texture) { $0.present(drawable) } }
    }
}
