import SwiftUI

/// How the light falls: the reflection wanders as the packaging turns.
struct PackagingLight: Equatable {
    /// Degrees.
    var yaw: Double = 0
    var pitch: Double = 0
}

/// A cover in its packaging, seen from the front.
struct PackagedCoverView: View {
    let packaging: GamePackaging
    let image: NSImage?
    let title: String
    /// Of a cover without packaging.
    var cornerRadius: CGFloat = 0
    var light = PackagingLight()

    var body: some View {
        if packaging.kind == .bare {
            GameCoverView(image: image, title: title, cornerRadius: cornerRadius)
        } else {
            PackagingSide(packaging: packaging, margins: packaging.front, light: light, hinge: true) {
                GameCoverView(image: image, title: title, cornerRadius: 0)
            }
        }
    }
}

/// The front or the back: a picture, and the packaging around and over it.
struct PackagingSide<Picture: View>: View {
    let packaging: GamePackaging
    let margins: GamePackaging.Margins
    let light: PackagingLight
    /// The front has it on its left. The back shows none.
    let hinge: Bool
    @ViewBuilder let picture: Picture

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let unit = packaging.unit(height: size.height)
            let rect = packaging.pictureRect(margins: margins, in: size)
            let shape = RoundedRectangle(cornerRadius: unit * radius, style: .continuous)
            ZStack(alignment: .topLeading) {
                if packaging.kind != .carton { PlasticFill(plastic: packaging.plastic) }
                picture
                    .frame(width: rect.width, height: rect.height)
                    .overlay { pictureEdge(unit: unit) }
                    .offset(x: rect.minX, y: rect.minY)
                switch packaging.kind {
                case .jewelCase: JewelCaseDetails(packaging: packaging, rect: rect, size: size, unit: unit, hinge: hinge)
                case .keepCase: KeepCaseDetails(plastic: packaging.plastic, rect: rect, size: size, unit: unit, hinge: hinge)
                case .carton: CartonWear(unit: unit)
                case .bare: EmptyView()
                }
                Reflection(strength: packaging.kind == .carton ? 0.05 : 0.17, light: light)
                rim(shape, unit: unit)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
        }
    }

    private var radius: CGFloat {
        switch packaging.kind {
        case .bare, .carton: 0.002
        case .jewelCase: 0.008
        case .keepCase: 0.018
        }
    }

    /// Paper lies a little below the plastic around it.
    @ViewBuilder private func pictureEdge(unit: CGFloat) -> some View {
        if packaging.kind != .carton {
            Rectangle().strokeBorder(.black.opacity(0.55), lineWidth: unit * 0.004)
            Rectangle().inset(by: -unit * 0.003).strokeBorder(.white.opacity(0.16), lineWidth: unit * 0.003)
        }
    }

    /// The edge catches the light at the top left and loses it below.
    private func rim(_ shape: RoundedRectangle, unit: CGFloat) -> some View {
        shape.strokeBorder(
            LinearGradient(
                stops: packaging.kind == .carton
                    ? [.init(color: .white.opacity(0.35), location: 0), .init(color: .white.opacity(0.05), location: 0.5), .init(color: .black.opacity(0.35), location: 1)]
                    : [.init(color: .white.opacity(0.6), location: 0), .init(color: .white.opacity(0.18), location: 0.45), .init(color: .white.opacity(0.32), location: 1)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ),
            lineWidth: max(unit * 0.0045, 0.5)
        )
    }
}

/// Moulded plastic, lit from above.
struct PlasticFill: View {
    let plastic: GamePackaging.Plastic

    var body: some View {
        LinearGradient(colors: Self.colors(plastic), startPoint: .top, endPoint: .bottom)
    }

    static func colors(_ plastic: GamePackaging.Plastic) -> [Color] {
        switch plastic {
        case .black: [Color(white: 0.25), Color(white: 0.13), Color(white: 0.09)]
        case .white: [Color(white: 0.97), Color(white: 0.88), Color(white: 0.8)]
        case .clear: [Color(red: 0.66, green: 0.71, blue: 0.75), Color(red: 0.45, green: 0.5, blue: 0.55), Color(red: 0.36, green: 0.4, blue: 0.45)]
        }
    }
}

/// A broad band of light across gloss.
private struct Reflection: View {
    let strength: Double
    let light: PackagingLight

    var body: some View {
        // Leaves by one side as the packaging turns away.
        let middle = 0.24 + light.yaw / 70 - light.pitch / 160
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .white.opacity(strength * 0.55), location: 0.3),
                .init(color: .white.opacity(strength), location: 0.47),
                .init(color: .white.opacity(strength * 0.25), location: 0.49),
                .init(color: .clear, location: 1),
            ],
            startPoint: UnitPoint(x: middle - 0.55, y: -0.1), endPoint: UnitPoint(x: middle + 0.55, y: 0.75)
        )
        .blendMode(.screen)
        .allowsHitTesting(false)
    }
}

private struct JewelCaseDetails: View {
    let packaging: GamePackaging
    let rect: CGRect
    let size: CGSize
    let unit: CGFloat
    let hinge: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if hinge { hingeStrip }
            holdingTabs
            rimNotches
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// The dark tray, seen through the lid beside the booklet.
    private var hingeStrip: some View {
        let width = rect.minX
        return ZStack(alignment: .leading) {
            LinearGradient(
                stops: [
                    .init(color: Color(white: 0.34), location: 0),
                    .init(color: Color(white: 0.17), location: 0.1),
                    .init(color: Color(white: 0.21), location: 0.42),
                    .init(color: Color(white: 0.15), location: 0.7),
                    .init(color: Color(white: 0.1), location: 1),
                ],
                startPoint: .leading, endPoint: .trailing
            )
            LinearGradient(colors: [.white.opacity(0.1), .clear, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom)
            // The lid's fold, then the step down to the booklet.
            groove(at: 0.13 * width, light: 0.16)
            groove(at: 0.76 * width, light: 0.3)
            groove(at: 0.86 * width, light: 0.14)
            groove(at: 0.95 * width, light: 0.42)
            if let text = packaging.hingeText { pressed(text, width: width) }
        }
        .frame(width: width, height: size.height)
        .clipped()
    }

    private func groove(at x: CGFloat, light: Double) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(.black.opacity(0.6))
            Rectangle().fill(.white.opacity(light))
        }
        .frame(width: unit * 0.0075)
        .offset(x: x)
    }

    /// Raised letters of the same plastic: only their edges show.
    private func pressed(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: unit * 0.066, weight: .medium))
            .kerning(unit * 0.002)
            .foregroundStyle(Color(white: 0.1))
            .shadow(color: .white.opacity(0.28), radius: 0, x: -unit * 0.0022, y: unit * 0.0022)
            .fixedSize()
            .rotationEffect(.degrees(-90))
            .frame(width: width * 0.62, height: size.height)
            .offset(x: width * 0.13)
    }

    /// Half moons that keep the booklet in.
    private var holdingTabs: some View {
        ForEach([0.3, 0.76], id: \.self) { along in
            ForEach([true, false], id: \.self) { isTop in
                Ellipse()
                    .fill(.black.opacity(0.3))
                    .overlay(Ellipse().strokeBorder(.white.opacity(0.2), lineWidth: unit * 0.0025))
                    .frame(width: unit * 0.13, height: unit * 0.05)
                    .position(x: rect.minX + rect.width * along, y: isTop ? rect.minY : rect.maxY)
            }
        }
        .mask(Rectangle().frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY))
    }

    /// Thicker places of the clear rim, brighter than the rest.
    private var rimNotches: some View {
        let edge = size.width - rect.maxX
        return ZStack {
            ForEach([0.22, 0.78], id: \.self) { along in
                Capsule().fill(.white.opacity(0.3))
                    .frame(width: edge * 0.3, height: unit * 0.13)
                    .position(x: size.width - edge * 0.42, y: size.height * along)
                ForEach([rect.minY * 0.5, size.height - rect.minY * 0.5], id: \.self) { y in
                    Capsule().fill(.white.opacity(0.24))
                        .frame(width: unit * 0.15, height: rect.minY * 0.34)
                        .position(x: rect.minX + rect.width * along, y: y)
                }
            }
        }
    }
}

private struct KeepCaseDetails: View {
    let plastic: GamePackaging.Plastic
    let rect: CGRect
    let size: CGSize
    let unit: CGFloat
    let hinge: Bool

    private var isLight: Bool { plastic != .black }

    var body: some View {
        ZStack(alignment: .topLeading) {
            foldShade
            lips
            thumbNotch
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// The shell bends into the spine under the sleeve.
    private var foldShade: some View {
        let width = unit * 0.05
        return LinearGradient(
            stops: [
                .init(color: .black.opacity(0.45), location: 0),
                .init(color: .white.opacity(0.22), location: 0.22),
                .init(color: .clear, location: 0.5),
                .init(color: .black.opacity(0.28), location: 0.8),
                .init(color: .white.opacity(0.1), location: 0.88),
                .init(color: .clear, location: 1),
            ],
            startPoint: hinge ? .leading : .trailing, endPoint: hinge ? .trailing : .leading
        )
        .frame(width: width, height: size.height)
        .offset(x: hinge ? 0 : size.width - width)
    }

    /// The moulded ledge above and below the sleeve, with its small gaps.
    private var lips: some View {
        ForEach([true, false], id: \.self) { isTop in
            let y = isTop ? rect.minY * 0.55 : size.height - rect.minY * 0.55
            Rectangle().fill(.white.opacity(isLight ? 0.6 : 0.2))
                .frame(width: size.width, height: unit * 0.003)
                .position(x: size.width / 2, y: y)
            ForEach([0.08, 0.36, 0.64, 0.92], id: \.self) { along in
                Rectangle().fill(.black.opacity(isLight ? 0.25 : 0.7))
                    .frame(width: unit * 0.006, height: rect.minY * 0.8)
                    .position(x: size.width * along, y: y)
            }
        }
    }

    /// Where a thumb opens it.
    private var thumbNotch: some View {
        let edge = max(rect.minX, size.width - rect.maxX)
        return Capsule()
            .fill(LinearGradient(
                colors: [.black.opacity(isLight ? 0.25 : 0.65), .white.opacity(isLight ? 0.5 : 0.18)],
                startPoint: .leading, endPoint: .trailing
            ))
            .frame(width: edge * 0.5, height: unit * 0.16)
            .position(x: hinge ? size.width - edge * 0.45 : edge * 0.45, y: size.height / 2)
    }
}

/// Card goes pale along its folds and dull towards them.
private struct CartonWear: View {
    let unit: CGFloat

    var body: some View {
        ZStack {
            Rectangle().strokeBorder(.white.opacity(0.22), lineWidth: unit * 0.004).blur(radius: unit * 0.002)
            Rectangle().strokeBorder(.black.opacity(0.35), lineWidth: unit * 0.03).blur(radius: unit * 0.02).opacity(0.6)
            LinearGradient(colors: [.white.opacity(0.07), .clear, .black.opacity(0.16)], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// A side without a picture. `size` has the thickness as its shorter length.
struct PackagingEdge: View {
    let packaging: GamePackaging
    /// Of card.
    let color: Color
    let size: CGSize

    var body: some View {
        let isUpright = size.height >= size.width
        let (start, end): (UnitPoint, UnitPoint) = isUpright ? (.leading, .trailing) : (.top, .bottom)
        ZStack {
            switch packaging.kind {
            case .bare, .carton:
                color
                LinearGradient(colors: [.white.opacity(0.14), .clear, .black.opacity(0.25)], startPoint: start, endPoint: end)
                Rectangle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            case .jewelCase, .keepCase:
                PlasticFill(plastic: packaging.plastic)
                // Two halves meet at a seam; clear lids show the dark tray.
                LinearGradient(stops: seam, startPoint: start, endPoint: end)
                grips(isUpright: isUpright)
                Rectangle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5)
            }
        }
    }

    private var seam: [Gradient.Stop] {
        let line = packaging.kind == .jewelCase ? 0.3 : 0.5
        return [
            .init(color: .white.opacity(0.35), location: 0),
            .init(color: .white.opacity(0.06), location: 0.1),
            .init(color: .clear, location: line - 0.05),
            .init(color: .black.opacity(0.75), location: line - 0.03),
            .init(color: .black.opacity(0.75), location: line + 0.02),
            .init(color: .white.opacity(0.4), location: line + 0.04),
            .init(color: .clear, location: line + 0.14),
            .init(color: .black.opacity(0.2), location: 0.86),
            .init(color: .white.opacity(0.28), location: 1),
        ]
    }

    /// Short gaps moulded into the longer way of the edge.
    private func grips(isUpright: Bool) -> some View {
        let (length, thickness) = isUpright ? (size.height, size.width) : (size.width, size.height)
        return ForEach([0.12, 0.3, 0.7, 0.88], id: \.self) { along in
            RoundedRectangle(cornerRadius: thickness * 0.06)
                .fill(.black.opacity(packaging.plastic == .black ? 0.45 : 0.18))
                .frame(width: isUpright ? thickness * 0.34 : length * 0.07, height: isUpright ? length * 0.07 : thickness * 0.34)
                .position(
                    x: isUpright ? thickness * 0.68 : length * along,
                    y: isUpright ? length * along : thickness * 0.68
                )
        }
    }
}

/// The narrow side with the title.
struct PackagingSpine: View {
    let packaging: GamePackaging
    let image: NSImage?
    let title: String
    let color: Color
    let size: CGSize

    var body: some View {
        let inset = inset
        ZStack {
            PackagingEdge(packaging: packaging, color: color, size: size)
            label
                .frame(width: size.width - 2 * inset.width, height: size.height - 2 * inset.height)
                .overlay(Rectangle().strokeBorder(.black.opacity(0.4), lineWidth: 0.5))
            // Round, or behind plastic: bright along the middle.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.4), location: 0),
                    .init(color: .white.opacity(packaging.kind == .carton ? 0.04 : 0.2), location: 0.3),
                    .init(color: .clear, location: 0.6),
                    .init(color: .black.opacity(0.35), location: 1),
                ],
                startPoint: .leading, endPoint: .trailing
            )
        }
    }

    private var inset: CGSize {
        switch packaging.kind {
        case .bare, .carton: .zero
        case .jewelCase: CGSize(width: size.width * 0.16, height: size.height * 0.02)
        case .keepCase: CGSize(width: 0, height: size.height * 0.018)
        }
    }

    @ViewBuilder private var label: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high)
        } else {
            color.overlay {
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
    }
}
