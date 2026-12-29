import SwiftUI

/// What shows of a PlayStation 3 game's case around its sleeve: pale milky
/// plastic with marks raised out of the broad strip on top.
struct BlurayCaseDetails: View {
    let embossing: GamePackaging.Embossing?
    let rect: CGRect
    let size: CGSize
    let unit: CGFloat
    let cornerRadius: CGFloat
    /// The spine is on the left; from behind, on the right.
    let hinge: Bool

    private var openingWidth: CGFloat { max(rect.minX, size.width - rect.maxX) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            strip
            foot
            openingEdge
            panel
            ticks
            sleeveEdge
            fold
            if let embossing { marks(embossing) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// The bare plastic above the sleeve.
    private var strip: some View {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(0.7), location: 0),
                .init(color: .white.opacity(0.12), location: 0.1),
                .init(color: .black.opacity(0.03), location: 0.5),
                .init(color: .white.opacity(0.18), location: 0.93),
                .init(color: .black.opacity(0.22), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(width: size.width, height: rect.minY)
    }

    private var foot: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.2), location: 0),
                .init(color: .white.opacity(0.35), location: 0.14),
                .init(color: .clear, location: 0.6),
                .init(color: .black.opacity(0.12), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(width: size.width, height: size.height - rect.maxY)
        .offset(y: rect.maxY)
    }

    /// The side that opens, with a brighter flap for the thumb.
    private var openingEdge: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.25), location: 0),
                    .init(color: .white.opacity(0.3), location: 0.16),
                    .init(color: .clear, location: 0.45),
                    .init(color: .white.opacity(0.5), location: 1),
                ],
                startPoint: hinge ? .leading : .trailing, endPoint: hinge ? .trailing : .leading
            )
            .frame(height: rect.height)
            .position(x: openingWidth / 2, y: rect.midY)
            BlurayCaseFlap(cornerRadius: openingWidth * 0.22)
                .frame(width: openingWidth, height: size.height * BlurayCaseFlap.share)
                .offset(x: openingWidth * (hinge ? 0.36 : -0.36))
        }
        .frame(width: openingWidth, height: size.height)
        .clipped()
        .offset(x: hinge ? rect.maxX : 0)
    }

    /// The lid's front is a sheet of its own, inside the rounded frame.
    private var panel: some View {
        let inset = unit * 0.011
        let shape = RoundedRectangle(cornerRadius: max(cornerRadius - inset, 0), style: .continuous)
        return ZStack {
            shape.strokeBorder(.black.opacity(0.13), lineWidth: unit * 0.0025)
            shape.inset(by: unit * 0.0025).strokeBorder(.white.opacity(0.75), lineWidth: unit * 0.0025)
        }
        .frame(width: size.width - 2 * inset, height: size.height - 2 * inset)
        .offset(x: inset, y: inset)
        // Under the sleeve's film it does not show.
        .mask(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Rectangle().frame(width: size.width, height: rect.minY)
                Rectangle().frame(width: size.width, height: size.height - rect.maxY).offset(y: rect.maxY)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }

    /// Where the lid clips on, at the top and the bottom.
    private var ticks: some View {
        ForEach([0.29, 0.78], id: \.self) { along in
            ForEach([true, false], id: \.self) { isTop in
                HStack(spacing: 0) {
                    Rectangle().fill(.black.opacity(0.16))
                    Rectangle().fill(.white.opacity(0.8))
                }
                .frame(width: unit * 0.005, height: unit * 0.011)
                .position(x: size.width * (hinge ? along : 1 - along), y: isTop ? unit * 0.0055 : size.height - unit * 0.0055)
            }
        }
    }

    /// The plastic casts a slim shadow on the paper below it.
    private var sleeveEdge: some View {
        LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
            .frame(width: rect.width, height: unit * 0.007)
            .offset(x: rect.minX, y: rect.minY)
    }

    /// Light along the bend where the sleeve goes round the spine.
    private var fold: some View {
        let width = unit * 0.022
        return LinearGradient(
            stops: [
                .init(color: .white.opacity(0.2), location: 0),
                .init(color: .white.opacity(0.6), location: 0.14),
                .init(color: .white.opacity(0.14), location: 0.4),
                .init(color: .clear, location: 1),
            ],
            startPoint: hinge ? .leading : .trailing, endPoint: hinge ? .trailing : .leading
        )
        .frame(width: width, height: rect.height)
        .offset(x: hinge ? 0 : size.width - width, y: rect.minY)
    }

    private func marks(_ embossing: GamePackaging.Embossing) -> some View {
        let height = rect.minY
        return ZStack(alignment: .topLeading) {
            RaisedDiscMark(text: embossing.format, height: height * 0.62)
                .offset(x: size.width * 0.06, y: height * 0.23)
            ZStack(alignment: .topTrailing) {
                // Seen again, faintly, on the inside of the plastic.
                consoleName(embossing.console, height: height).opacity(0.3).offset(x: -unit * 0.045, y: height * 0.17)
                consoleName(embossing.console, height: height)
            }
            .frame(width: size.width * 0.965, alignment: .topTrailing)
            .offset(y: height * 0.3)
        }
        .frame(width: size.width, height: height, alignment: .topLeading)
    }

    private func consoleName(_ text: String, height: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: height * 0.235, weight: .medium).width(.expanded))
            .kerning(height * 0.055)
            .lineLimit(1)
            .fixedSize()
            .modifier(Raised(scale: height * 0.235))
    }
}

/// Raised in the plastic's own colour: only lit and shaded edges show.
private struct Raised: ViewModifier {
    /// The height of the letters.
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color(white: 0.885))
            .shadow(color: .white, radius: 0, x: -scale * 0.035, y: -scale * 0.04)
            .shadow(color: .black.opacity(0.42), radius: scale * 0.025, x: scale * 0.035, y: scale * 0.045)
    }
}

/// A disc swept into a letter, over the name of its format.
private struct RaisedDiscMark: View {
    let text: String
    let height: CGFloat

    private struct Sweep: Shape {
        func path(in rect: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
            var path = Path()
            // The stem, then the bowl it runs into.
            path.move(to: at(0.24, 0.02))
            path.addLine(to: at(0.16, 0.66))
            path.addCurve(to: at(0.5, 0.94), control1: at(0.14, 0.86), control2: at(0.3, 0.94))
            path.addCurve(to: at(1, 0.48), control1: at(0.78, 0.94), control2: at(1, 0.74))
            path.addCurve(to: at(0.42, 0.04), control1: at(1, 0.2), control2: at(0.74, 0.04))
            path.addEllipse(in: CGRect(x: rect.minX + 0.34 * rect.width, y: rect.minY + 0.38 * rect.height, width: 0.32 * rect.width, height: 0.3 * rect.height))
            return path
        }
    }

    var body: some View {
        VStack(spacing: height * 0.05) {
            Sweep()
                .stroke(style: StrokeStyle(lineWidth: height * 0.085, lineCap: .round, lineJoin: .round))
                .frame(width: height * 1.25, height: height * 0.58)
            Text(verbatim: text)
                .font(.system(size: height * 0.25, weight: .semibold).width(.expanded).italic())
                .lineLimit(1)
                .fixedSize()
        }
        .modifier(Raised(scale: height * 0.3))
    }
}

/// The part of the lid a thumb lifts.
struct BlurayCaseFlap: View {
    /// Of the case's height.
    static let share: CGFloat = 0.54

    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(Color(white: 0.94))
            .overlay(shape.strokeBorder(.black.opacity(0.16), lineWidth: cornerRadius * 0.16))
    }
}

/// The thickness of the case, also round its corners: two pale halves.
struct BlurayCaseEdge: View {
    enum Part { case opening, spine, end, corner }

    let part: Part
    let size: CGSize

    var body: some View {
        let isAcross = part != .end
        let (start, end): (UnitPoint, UnitPoint) = isAcross ? (.leading, .trailing) : (.top, .bottom)
        ZStack {
            PlasticFill(plastic: .frosted, isRaised: true)
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.8), location: 0),
                    .init(color: .white.opacity(0.15), location: 0.1),
                    .init(color: .clear, location: 0.46),
                    .init(color: .black.opacity(0.24), location: 0.49),
                    .init(color: .black.opacity(0.24), location: 0.505),
                    .init(color: .white.opacity(0.6), location: 0.53),
                    .init(color: .clear, location: 0.62),
                    .init(color: .white.opacity(0.15), location: 0.9),
                    .init(color: .white.opacity(0.7), location: 1),
                ],
                startPoint: start, endPoint: end
            )
            if part == .opening {
                BlurayCaseFlap(cornerRadius: size.width * 0.1)
                    .frame(width: size.width * 0.66, height: size.height * BlurayCaseFlap.share)
            }
        }
    }
}
