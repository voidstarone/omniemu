/// Fits the picture into the screen, with black bars where shapes differ.
public enum PictureFit {
    /// The part of the screen the picture covers in each direction, 1 being
    /// all of it.
    public static func extent(aspectRatio: Double, width: Double, height: Double) -> SIMD2<Double> {
        guard aspectRatio > 0, width > 0, height > 0 else { return SIMD2(1, 1) }
        let relative = aspectRatio / (width / height)
        return relative > 1 ? SIMD2(1, 1 / relative) : SIMD2(relative, 1)
    }
}
