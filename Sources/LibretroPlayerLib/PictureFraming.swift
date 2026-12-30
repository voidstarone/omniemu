import CoreGraphics

/// Where the picture is within the player's view. Coordinates go from -1 to
/// 1, left to right and top to bottom, as a gun's aim does.
public struct PicturePlacement: Equatable, Sendable {
    public var center = SIMD2(0.0, 0.0)
    /// The part of the view the picture covers in each direction.
    public var extent: SIMD2<Double>
}

/// Decides where in the view the picture goes. The renderer and the guns
/// both ask here, so shots land where the picture is.
public protocol PictureFraming: Sendable {
    func placement(aspectRatio: Double, in view: CGSize) -> PicturePlacement
}

/// As large as it fits, with black bars.
public struct WholeViewFramingImpl: PictureFraming {
    public init() {}

    public func placement(aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        PicturePlacement(extent: PictureFit.extent(aspectRatio: aspectRatio, width: view.width, height: view.height))
    }
}
