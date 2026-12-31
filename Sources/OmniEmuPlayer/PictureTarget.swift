import Metal
import os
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

/// The same for a layer the game must never wait for, as the one in OmniEmu's
/// window while the TV has the game: a picture without room is left out. A
/// window in the Dock may keep its pictures.
@MainActor
final class SpareLayerTargetImpl: PictureTarget {
    /// One less than the layer has, which `nextDrawable` waits for.
    private let mostUnderWay: Int
    private let target: LayerTargetImpl
    private let underWay = OSAllocatedUnfairLock(initialState: 0)

    init(layer: CAMetalLayer) {
        mostUnderWay = layer.maximumDrawableCount - 1
        target = LayerTargetImpl(layer: layer)
    }

    var size: CGSize { target.size }
    func resize(to size: CGSize) { target.resize(to: size) }

    func next() -> PicturePlace? {
        guard underWay.withLock({ $0 }) < mostUnderWay, let drawable = target.nextDrawable() else { return nil }
        return PicturePlace(texture: drawable.texture) { [underWay] commands in
            underWay.withLock { $0 += 1 }
            Self.count(drawable, down: underWay)
            commands.present(drawable)
        }
    }

    /// Nonisolated, as Metal calls back on a thread of its own.
    private nonisolated static func count(_ drawable: CAMetalDrawable, down underWay: OSAllocatedUnfairLock<Int>) {
        drawable.addPresentedHandler { _ in underWay.withLock { $0 -= 1 } }
    }
}

/// Shows pictures in a Metal layer.
@MainActor
final class LayerTargetImpl: PictureTarget {
    private let layer: CAMetalLayer

    init(layer: CAMetalLayer) { self.layer = layer }

    var size: CGSize { layer.drawableSize }
    func resize(to size: CGSize) { layer.drawableSize = size }
    func nextDrawable() -> CAMetalDrawable? { layer.nextDrawable() }

    func next() -> PicturePlace? {
        nextDrawable().map { drawable in PicturePlace(texture: drawable.texture) { $0.present(drawable) } }
    }
}
