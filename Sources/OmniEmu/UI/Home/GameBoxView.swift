import SwiftUI

/// What a box is covered with.
struct BoxPictures {
    var front: NSImage?
    var back: NSImage?
    var spine: NSImage?
    /// For the sides there is no picture of.
    var edge = plainEdge

    static let plainEdge = Color(white: 0.16)

    /// The cover's average colour, a little darker.
    static func edge(of cover: NSImage?) -> Color {
        guard let image = cover?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return plainEdge }
        var pixel = [UInt8](repeating: 0, count: 4)
        let isDrawn = pixel.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard isDrawn else { return plainEdge }
        let (red, green, blue) = (Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
        return Color(.sRGB, red: red / 255 * 0.7, green: green / 255 * 0.7, blue: blue / 255 * 0.7)
    }
}

/// The cover as a box, on its way or in place. On the page it rests at an
/// angle that shows its spine, and a drag turns it all the way round.
struct FlyingBoxView: View {
    private struct Turn: Equatable {
        var yaw: Double = 0
        var pitch: Double = 0
    }

    private static let maximumPitch: Double = 55
    private static let degreesPerPoint = 0.45

    let pictures: BoxPictures
    let packaging: GamePackaging
    let title: String
    let rect: CGRect
    let stage: HomeModel.Page.Stage
    let onClick: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// Straight on, as on the shelf and in the grid.
    @State private var turn = Turn()
    /// Where the drag in progress took hold of the box.
    @State private var dragStart: Turn?

    var body: some View {
        TurnedBoxView(
            pictures: pictures, packaging: packaging, title: title,
            width: rect.width, height: rect.height,
            depthRatio: packaging.depth ?? BoxGeometry.depthRatio(spine: pictures.spine?.size),
            yaw: turn.yaw, pitch: turn.pitch
        )
        .shadow(color: HomeColors.pageShadow, radius: 18, y: 8)
        .overlay(DragArea(onClick: onClick, onDrag: drag, onDragEnd: endDrag))
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Enlarge Cover"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onClick() }
        // Sides that come into view on the way join the box where it is, not
        // where it is going.
        .geometryGroup()
        .position(x: rect.midX, y: rect.midY)
        .onChange(of: stage, initial: true) { old, stage in
            guard stage != .arriving else { return }
            // A box turned by hand is enlarged as it is.
            if stage == .zoomed, old == .shown, turn != Turn(yaw: GamePackaging.restingYaw) { return }
            dragStart = nil
            let target = stage == .leaving ? 0 : GamePackaging.restingYaw
            // The nearest one, not all the way back through every turn.
            let nearest = target + ((turn.yaw - target) / 360).rounded() * 360
            withAnimation(reducesMotion ? nil : .spring(duration: 0.6, bounce: 0.12)) { turn = Turn(yaw: nearest) } completion: {
                if turn == Turn(yaw: nearest) { turn = Turn(yaw: target) }
            }
        }
    }

    private func drag(_ distance: CGSize) {
        let start = dragStart ?? turn
        dragStart = start
        turn = Self.turned(start, by: distance)
    }

    /// It goes on turning a little when let go in motion.
    private func endDrag(_ distance: CGSize) {
        let start = dragStart ?? turn
        dragStart = nil
        guard !reducesMotion else { return }
        withAnimation(.easeOut(duration: 0.6)) { turn = Self.turned(start, by: distance) }
    }

    private static func turned(_ start: Turn, by distance: CGSize) -> Turn {
        Turn(
            yaw: start.yaw + distance.width * degreesPerPoint,
            pitch: min(max(start.pitch - distance.height * degreesPerPoint, -maximumPitch), maximumPitch)
        )
    }
}

/// The faces in view, redrawn for every step of an animation.
struct TurnedBoxView: View, @MainActor Animatable {
    typealias Four = AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<Double, Double>>

    let pictures: BoxPictures
    let packaging: GamePackaging
    let title: String
    var width: CGFloat
    var height: CGFloat
    var depthRatio: CGFloat
    /// Degrees.
    var yaw: Double
    var pitch: Double

    var animatableData: AnimatablePair<Four, CGFloat> {
        get { AnimatablePair(Four(AnimatablePair(width, height), AnimatablePair(yaw, pitch)), depthRatio) }
        set {
            width = newValue.first.first.first
            height = newValue.first.first.second
            yaw = newValue.first.second.first
            pitch = newValue.first.second.second
            depthRatio = newValue.second
        }
    }

    var body: some View {
        let size = CGSize(width: max(width, 1), height: max(height, 1))
        let box = BoxGeometry(
            size: size, depth: size.height * depthRatio, yaw: yaw * .pi / 180, pitch: pitch * .pi / 180,
            cornerRadius: packaging.cornerRadius * packaging.unit(height: size.height)
        )
        ZStack {
            ForEach(box.visibleCornerStrips) { strip in
                BlurayCaseEdge(part: .corner, size: strip.size)
                    .frame(width: strip.size.width, height: strip.size.height)
                    .overlay(shade(strip.brightness))
                    .projectionEffect(ProjectionTransform(strip.transform))
                    .frame(width: size.width, height: size.height)
                    .transition(.identity)
            }
            ForEach(box.visibleFaces, id: \.self) { face in
                BoxFaceView(
                    face: face, box: box, pictures: pictures, packaging: packaging, title: title,
                    light: PackagingLight(yaw: yaw, pitch: pitch), shade: shade(box.brightness(of: face))
                )
                .projectionEffect(ProjectionTransform(box.transform(of: face)))
                .transition(.identity)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func shade(_ brightness: CGFloat) -> Color {
        .black.opacity((1 - brightness) * packaging.shadeStrength)
    }
}

extension GamePackaging {
    /// How black a side is that is seen edge on. Milky plastic passes light
    /// on: its sides are darker by less.
    var shadeStrength: Double { plastic == .frosted ? 0.24 : 0.45 }
}

/// One side of a box as it looks from straight ahead.
struct BoxFaceView: View {
    let face: BoxGeometry.Face
    let box: BoxGeometry
    let pictures: BoxPictures
    let packaging: GamePackaging
    let title: String
    let light: PackagingLight
    var shade = Color.clear

    var body: some View {
        let size = box.size(of: face)
        content(size: size)
            .frame(width: size.width, height: size.height)
            .overlay(shade)
            .mask(straightPart)
    }

    /// Sides end where the corners' bends begin.
    private var straightPart: some View {
        let edges: Edge.Set = switch face {
        case .front, .back: []
        case .spine, .right: .vertical
        case .top, .bottom: .horizontal
        }
        return Rectangle().padding(edges, box.cornerRadius)
    }

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        switch face {
        case .front:
            PackagedCoverView(packaging: packaging, image: pictures.front, title: title, light: light)
        case .back:
            PackagingSide(
                packaging: packaging, margins: packaging.back, light: PackagingLight(yaw: light.yaw - 180, pitch: light.pitch), hinge: false
            ) {
                let rect = packaging.pictureRect(margins: packaging.back, in: size)
                if let back = pictures.back { BoxBackView(image: back, size: rect.size) } else { pictures.edge }
            }
        case .spine:
            PackagingSpine(packaging: packaging, image: pictures.spine, title: title, color: pictures.edge, size: size)
        case .right, .top, .bottom:
            PackagingEdge(packaging: packaging, color: pictures.edge, size: size)
        }
    }
}

/// Covers the back with the whole scan. It is rarely quite the front's shape,
/// and cutting it to size would cut into its text.
private struct BoxBackView: View {
    let image: NSImage
    let size: CGSize

    var body: some View {
        let isSideways = BoxGeometry.isSideways(image.size, on: size)
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: isSideways ? size.height : size.width, height: isSideways ? size.width : size.height)
            .rotationEffect(.degrees(isSideways ? -90 : 0))
            .frame(width: size.width, height: size.height)
    }
}
