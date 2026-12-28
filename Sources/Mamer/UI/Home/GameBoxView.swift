import SwiftUI

/// What a box is covered with.
struct BoxPictures {
    var front: NSImage?
    var back: NSImage?
    var spine: NSImage?
    /// For the sides there is no picture of.
    var edge = Color(white: 0.16)

    /// The cover's average colour, a little darker.
    static func edge(of cover: NSImage?) -> Color {
        guard let image = cover?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return Color(white: 0.16) }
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
        guard isDrawn else { return Color(white: 0.16) }
        let (red, green, blue) = (Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
        return Color(.sRGB, red: red / 255 * 0.7, green: green / 255 * 0.7, blue: blue / 255 * 0.7)
    }
}

/// The cover as a box, on its way or in place. Enlarged, it shows its spine
/// and turns all the way round with a drag.
struct FlyingBoxView: View {
    private struct Turn: Equatable {
        var yaw: Double = 0
        var pitch: Double = 0
    }

    /// Enough to see that there is more than a front.
    private static let enlargedTurn = Turn(yaw: 28, pitch: 0)
    private static let maximumPitch: Double = 55
    private static let degreesPerPoint = 0.45

    let pictures: BoxPictures
    let title: String
    let rect: CGRect
    let isZoomed: Bool
    let onClick: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var turn = Turn()
    /// Where the drag in progress took hold of the box.
    @State private var dragStart: Turn?

    var body: some View {
        TurnedBoxView(
            pictures: pictures, title: title, cornerRadius: isZoomed ? 1 : 6,
            width: rect.width, height: rect.height, depthRatio: BoxGeometry.depthRatio(spine: pictures.spine?.size),
            yaw: turn.yaw, pitch: turn.pitch
        )
        .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
        .contentShape(Rectangle())
        .onTapGesture(perform: onClick)
        .gesture(turning, isEnabled: isZoomed)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Enlarge Cover"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onClick() }
        .position(x: rect.midX, y: rect.midY)
        .onAppear { if isZoomed { turn = Self.enlargedTurn } }
        .onChange(of: isZoomed) { _, isZoomed in
            dragStart = nil
            // The nearest front, not all the way back through every turn.
            let front = Turn(yaw: (turn.yaw / 360).rounded() * 360)
            animate { turn = isZoomed ? Self.enlargedTurn : front } completion: {
                if !isZoomed { turn = Turn() }
            }
        }
    }

    private var turning: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { drag in
                let start = dragStart ?? turn
                dragStart = start
                turn = Self.turned(start, by: drag.translation)
            }
            .onEnded { drag in
                let start = dragStart ?? turn
                dragStart = nil
                guard !reducesMotion else { return }
                // It goes on turning a little when let go in motion.
                withAnimation(.easeOut(duration: 0.6)) { turn = Self.turned(start, by: drag.predictedEndTranslation) }
            }
    }

    private static func turned(_ start: Turn, by distance: CGSize) -> Turn {
        Turn(
            yaw: start.yaw + distance.width * degreesPerPoint,
            pitch: min(max(start.pitch - distance.height * degreesPerPoint, -maximumPitch), maximumPitch)
        )
    }

    private func animate(_ change: () -> Void, completion: @escaping () -> Void) {
        guard !reducesMotion else {
            change()
            return completion()
        }
        withAnimation(.spring(duration: 0.6, bounce: 0.12), change, completion: completion)
    }
}

/// The faces in view, redrawn for every step of an animation.
struct TurnedBoxView: View, @MainActor Animatable {
    typealias Four = AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<Double, Double>>

    let pictures: BoxPictures
    let title: String
    let cornerRadius: CGFloat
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
        let box = BoxGeometry(size: size, depth: size.height * depthRatio, yaw: yaw * .pi / 180, pitch: pitch * .pi / 180)
        ZStack {
            ForEach(box.visibleFaces, id: \.self) { face in
                let own = box.size(of: face)
                content(of: face, size: own)
                    .frame(width: own.width, height: own.height)
                    .overlay(Color.black.opacity((1 - box.brightness(of: face)) * 0.45))
                    .clipShape(RoundedRectangle(cornerRadius: face == .front ? cornerRadius : 0, style: .continuous))
                    .projectionEffect(ProjectionTransform(box.transform(of: face)))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    @ViewBuilder
    private func content(of face: BoxGeometry.Face, size: CGSize) -> some View {
        switch face {
        case .front:
            GameCoverView(image: pictures.front, title: title, cornerRadius: 0)
        case .back:
            if let back = pictures.back { BoxBackView(image: back, size: size) } else { pictures.edge }
        case .spine:
            if let spine = pictures.spine {
                Image(nsImage: spine).resizable().interpolation(.high)
            } else {
                pictures.edge.overlay {
                    Text(title)
                        .font(.system(size: size.width * 0.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                        .frame(width: size.height * 0.85, height: size.width)
                        .rotationEffect(.degrees(90))
                        .fixedSize()
                }
            }
        case .right, .top, .bottom:
            pictures.edge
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
