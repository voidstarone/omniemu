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
            let shape = outline(unit: unit)
            ZStack(alignment: .topLeading) {
                if packaging.kind != .carton { PlasticFill(plastic: packaging.plastic) }
                picture
                    .frame(width: rect.width, height: rect.height)
                    .overlay { pictureEdge(unit: unit) }
                    .offset(x: rect.minX, y: rect.minY)
                switch packaging.kind {
                case .jewelCase: JewelCaseDetails(packaging: packaging, rect: rect, size: size, unit: unit, hinge: hinge)
                case .keepCase: KeepCaseDetails(plastic: packaging.plastic, rect: rect, size: size, unit: unit, hinge: hinge)
                case .blurayCase:
                    BlurayCaseDetails(
                        embossing: hinge ? packaging.embossing : nil, rect: rect, size: size, unit: unit,
                        cornerRadius: packaging.cornerRadius * unit, hinge: hinge
                    )
                case .clamshell: ClamshellDetails(plastic: packaging.plastic, rect: rect, size: size, unit: unit, hinge: hinge)
                case .carton: CartonWear(unit: unit)
                case .bare: EmptyView()
                }
                if let gloss { Reflection(strength: gloss, light: light) }
                if !packaging.kind.isSleeved { rim(shape, unit: unit) }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
        }
    }

    private func outline(unit: CGFloat) -> UnevenRoundedRectangle {
        let (atSpine, atOpening): (CGFloat, CGFloat) = switch packaging.kind {
        case .bare, .carton: (0.002, 0.002)
        case .jewelCase: (0.008, 0.008)
        // Square where the sleeve goes round the spine.
        case .keepCase: (0, 0.014)
        case .blurayCase: (packaging.cornerRadius, packaging.cornerRadius)
        case .clamshell: (0, 0.026)
        }
        let (left, right) = hinge ? (atSpine * unit, atOpening * unit) : (atOpening * unit, atSpine * unit)
        return UnevenRoundedRectangle(
            topLeadingRadius: left, bottomLeadingRadius: left, bottomTrailingRadius: right, topTrailingRadius: right,
            style: .continuous
        )
    }

    /// Hard plastic shines, the soft film over a sleeve less so, card not at all.
    private var gloss: Double? {
        switch packaging.kind {
        case .bare, .carton: nil
        case .jewelCase: 0.17
        case .keepCase, .blurayCase, .clamshell: 0.1
        }
    }

    /// Paper lies a little below the plastic around it.
    @ViewBuilder private func pictureEdge(unit: CGFloat) -> some View {
        if packaging.kind == .jewelCase {
            Rectangle().strokeBorder(.black.opacity(0.55), lineWidth: unit * 0.004)
            Rectangle().inset(by: -unit * 0.003).strokeBorder(.white.opacity(0.16), lineWidth: unit * 0.003)
        }
    }

    /// The edge catches the light at the top left and loses it below.
    private func rim(_ shape: UnevenRoundedRectangle, unit: CGFloat) -> some View {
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
    /// Faces the light: as bright all over as others are at their top.
    var isRaised = false

    var body: some View {
        let colors = Self.colors(plastic)
        LinearGradient(colors: isRaised ? [colors[0], colors[0]] : colors, startPoint: .top, endPoint: .bottom)
    }

    static func colors(_ plastic: GamePackaging.Plastic) -> [Color] {
        switch plastic {
        case .black: [Color(white: 0.25), Color(white: 0.13), Color(white: 0.09)]
        case .white: [Color(white: 0.97), Color(white: 0.88), Color(white: 0.8)]
        // Tinted through, darker where it is thick.
        case .green: [Color(red: 0.42, green: 0.74, blue: 0.24), Color(red: 0.27, green: 0.58, blue: 0.13), Color(red: 0.2, green: 0.48, blue: 0.09)]
        case .blue: [Color(red: 0.25, green: 0.71, blue: 0.87), Color(red: 0.08, green: 0.56, blue: 0.75), Color(red: 0.04, green: 0.46, blue: 0.65)]
        case .frosted: [Color(red: 0.886, green: 0.886, blue: 0.894), Color(red: 0.875, green: 0.875, blue: 0.885), Color(red: 0.86, green: 0.86, blue: 0.872)]
        // What is behind it shows.
        case .clear: [
            Color(red: 0.8, green: 0.85, blue: 0.88).opacity(0.4), Color(red: 0.7, green: 0.76, blue: 0.8).opacity(0.3),
            Color(red: 0.62, green: 0.68, blue: 0.73).opacity(0.34),
        ]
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
            case .keepCase:
                KeepCaseEdge(plastic: packaging.plastic, isUpright: isUpright, size: size)
            case .blurayCase:
                BlurayCaseEdge(part: isUpright ? .opening : .end, size: size)
            case .clamshell:
                ClamshellEdge(plastic: packaging.plastic, isUpright: isUpright, size: size)
            case .jewelCase:
                PlasticFill(plastic: packaging.plastic)
                // Two halves meet at a seam; clear lids show the dark tray.
                LinearGradient(stops: seam, startPoint: start, endPoint: end)
                grips(isUpright: isUpright)
                Rectangle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5)
            }
        }
    }

    private var seam: [Gradient.Stop] {
        let line = 0.3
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
        ZStack {
            if packaging.kind == .blurayCase {
                BlurayCaseEdge(part: .spine, size: size)
            } else if packaging.kind.isSleeved {
                PlasticFill(plastic: packaging.plastic)
            } else {
                PackagingEdge(packaging: packaging, color: color, size: size)
            }
            let rect = labelRect
            label
                .frame(width: rect.width, height: rect.height)
                .overlay { if !packaging.kind.isSleeved { Rectangle().strokeBorder(.black.opacity(0.4), lineWidth: 0.5) } }
                .position(x: rect.midX, y: rect.midY)
            LinearGradient(stops: roundness, startPoint: .leading, endPoint: .trailing)
                .frame(height: packaging.kind == .blurayCase ? rect.height : nil)
                .position(x: rect.midX, y: packaging.kind == .blurayCase ? rect.midY : size.height / 2)
        }
    }

    /// Round, or behind plastic: bright along the middle.
    private var roundness: [Gradient.Stop] {
        // The spine of a clamshell is flat, between the folds it opens at.
        if packaging.kind == .clamshell {
            return [
                .init(color: .black.opacity(0.45), location: 0),
                .init(color: .white.opacity(0.12), location: 0.06),
                .init(color: .black.opacity(0.2), location: 0.1),
                .init(color: .white.opacity(0.05), location: 0.16),
                .init(color: .white.opacity(0.1), location: 0.5),
                .init(color: .clear, location: 0.86),
                .init(color: .black.opacity(0.3), location: 0.91),
                .init(color: .white.opacity(0.22), location: 0.96),
                .init(color: .white.opacity(0.08), location: 1),
            ]
        }
        // The same sleeve goes on over the front: no line between them.
        if packaging.kind == .keepCase || packaging.kind == .blurayCase {
            return [
                .init(color: .black.opacity(0.4), location: 0),
                .init(color: .white.opacity(0.03), location: 0.22),
                .init(color: .white.opacity(0.16), location: 0.45),
                .init(color: .white.opacity(0.03), location: 0.75),
                .init(color: .white.opacity(0.1), location: 1),
            ]
        }
        return [
            .init(color: .black.opacity(0.4), location: 0),
            .init(color: .white.opacity(packaging.kind == .carton ? 0.04 : 0.2), location: 0.3),
            .init(color: .clear, location: 0.6),
            .init(color: .black.opacity(0.35), location: 1),
        ]
    }

    private var labelRect: CGRect {
        let whole = CGRect(origin: .zero, size: size)
        return switch packaging.kind {
        case .bare, .carton: whole
        case .jewelCase: whole.insetBy(dx: size.width * 0.16, dy: size.height * 0.02)
        // As high as on the front, where the sleeve goes on.
        case .keepCase, .blurayCase, .clamshell:
            packaging.pictureRect(
                margins: GamePackaging.Margins(top: packaging.front.top, bottom: packaging.front.bottom), in: size
            )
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
                    .frame(width: labelRect.height * 0.85, height: size.width)
                    .rotationEffect(.degrees(90))
                    .fixedSize()
            }
        }
    }
}
