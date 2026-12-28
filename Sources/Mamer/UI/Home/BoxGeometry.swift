import QuartzCore

/// A game's box turned in space and seen in perspective. Pure. Unturned, its
/// front fills `size` exactly, so it can take the flat cover's place.
struct BoxGeometry: Equatable {
    enum Face: CaseIterable {
        case front, back
        /// On the left of the front, where Western boxes have it.
        case spine
        case right, top, bottom
    }

    var size: CGSize
    var depth: CGFloat
    /// Radians; positive brings the spine into view.
    var yaw: CGFloat
    /// Radians; positive brings the bottom into view.
    var pitch: CGFloat

    /// A disc case, for boxes without a scan of the spine.
    static let usualDepth: CGFloat = 0.1

    /// Depth per height, from the shape of the spine's scan.
    static func depthRatio(spine: CGSize?) -> CGFloat {
        guard let spine, spine.width > 0, spine.height > 0 else { return usualDepth }
        return min(max(spine.width / spine.height, 0.03), 0.35)
    }

    /// Some backs are printed, or were scanned, lying on their side.
    static func isSideways(_ scan: CGSize, on size: CGSize) -> Bool {
        guard scan.height > 0, size.height > 0 else { return false }
        let (scanned, needed) = (scan.width / scan.height, size.width / size.height)
        return (scanned > 1.2 && needed < 0.85) || (scanned < 0.85 && needed > 1.2)
    }

    func size(of face: Face) -> CGSize {
        switch face {
        case .front, .back: size
        case .spine, .right: CGSize(width: depth, height: size.height)
        case .top, .bottom: CGSize(width: size.width, height: depth)
        }
    }

    /// Never both of two opposite faces, so the visible ones cannot overlap.
    var visibleFaces: [Face] {
        Face.allCases.filter { face in
            let placed = CATransform3DConcat(placement(of: face), turn)
            // The face's middle, and the way it looks.
            let middle = (x: placed.m41, y: placed.m42, z: placed.m43)
            let normal = (x: placed.m31, y: placed.m32, z: placed.m33)
            return normal.z * (eyeDistance - middle.z) - normal.x * middle.x - normal.y * middle.y > 0.001
        }
    }

    /// 1 when a face looks at the viewer, 0 edge on.
    func brightness(of face: Face) -> CGFloat {
        max(CATransform3DConcat(placement(of: face), turn).m33, 0)
    }

    /// Takes a face lying flat in the middle of `size` to where it is seen,
    /// in coordinates starting at the face's own corner.
    func transform(of face: Face) -> CATransform3D {
        let own = size(of: face)
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / eyeDistance
        return [
            CATransform3DMakeTranslation(-own.width / 2, -own.height / 2, 0),
            placement(of: face),
            turn,
            perspective,
            CATransform3DMakeTranslation(own.width / 2, own.height / 2, 0),
        ].reduce(CATransform3DIdentity, CATransform3DConcat)
    }

    private var eyeDistance: CGFloat { max(size.width, size.height, 1) * 2.6 }

    /// About the middle of the box, with the unturned front at the screen.
    private var turn: CATransform3D {
        CATransform3DConcat(
            CATransform3DConcat(CATransform3DMakeRotation(yaw, 0, 1, 0), CATransform3DMakeRotation(pitch, 1, 0, 0)),
            CATransform3DMakeTranslation(0, 0, -depth / 2)
        )
    }

    /// From the middle of the box out to the face's place on it.
    private func placement(of face: Face) -> CATransform3D {
        let (distance, rotation): (CGFloat, CATransform3D) = switch face {
        case .front: (depth / 2, CATransform3DIdentity)
        case .back: (depth / 2, CATransform3DMakeRotation(.pi, 0, 1, 0))
        case .spine: (size.width / 2, CATransform3DMakeRotation(-.pi / 2, 0, 1, 0))
        case .right: (size.width / 2, CATransform3DMakeRotation(.pi / 2, 0, 1, 0))
        case .top: (size.height / 2, CATransform3DMakeRotation(.pi / 2, 1, 0, 0))
        case .bottom: (size.height / 2, CATransform3DMakeRotation(-.pi / 2, 1, 0, 0))
        }
        return CATransform3DConcat(CATransform3DMakeTranslation(0, 0, distance), rotation)
    }
}
