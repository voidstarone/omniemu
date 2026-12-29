import SwiftUI

/// The shell around a sleeve stands above it and shades its border.
private struct SleeveShade: View {
    let rect: CGRect
    let reach: CGFloat
    /// The spine is on the left; from behind, on the right.
    let hinge: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: reach).frame(maxHeight: .infinity, alignment: .top)
            LinearGradient(colors: [.clear, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                .frame(height: reach).frame(maxHeight: .infinity, alignment: .bottom)
            LinearGradient(colors: [.clear, .black.opacity(0.4)], startPoint: hinge ? .leading : .trailing, endPoint: hinge ? .trailing : .leading)
                .frame(width: reach).frame(maxWidth: .infinity, alignment: hinge ? .trailing : .leading)
        }
        .frame(width: rect.width, height: rect.height)
        .offset(x: rect.minX, y: rect.minY)
    }
}

/// What shows of a DVD case around its sleeve: a slim lip on every side but
/// the spine's, and the bend towards the spine.
struct KeepCaseDetails: View {
    let plastic: GamePackaging.Plastic
    let headline: GamePackaging.Headline?
    let rect: CGRect
    let size: CGSize
    let unit: CGFloat
    /// The spine is on the left; from behind, on the right.
    let hinge: Bool

    private var isLight: Bool { plastic != .black }
    private var shine: Color { .white.opacity(isLight ? 0.75 : 0.2) }
    private var shade: Color { .black.opacity(isLight ? 0.2 : 0.55) }
    private var openingWidth: CGFloat { max(rect.minX, size.width - rect.maxX) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            bend
            SleeveShade(rect: rect, reach: unit * 0.009, hinge: hinge)
            openingLip
            if rect.minY > lipHeight { brow }
            lip(height: min(rect.minY, lipHeight), isTop: true)
            lip(height: size.height - rect.maxY, isTop: false).offset(y: rect.maxY)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// The sleeve goes round the spine: a soft light along the bend.
    private var bend: some View {
        let width = unit * 0.045
        return LinearGradient(
            stops: [
                .init(color: .white.opacity(0.05), location: 0),
                .init(color: .white.opacity(0.26), location: 0.16),
                .init(color: .white.opacity(0.04), location: 0.36),
                .init(color: .black.opacity(0.22), location: 0.6),
                .init(color: .clear, location: 1),
            ],
            startPoint: hinge ? .leading : .trailing, endPoint: hinge ? .trailing : .leading
        )
        .frame(width: width, height: rect.height)
        .offset(x: hinge ? 0 : size.width - width, y: rect.minY)
    }

    private var lipHeight: CGFloat { unit * 0.022 }

    /// The bare plastic between the lip and a sleeve that ends below it.
    private var brow: some View {
        let height = rect.minY - lipHeight
        return ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.3), location: 0),
                    .init(color: .white.opacity(0.16), location: 0.12),
                    .init(color: .white.opacity(0.03), location: 0.6),
                    .init(color: .black.opacity(0.22), location: 0.94),
                    .init(color: .white.opacity(0.5), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            if let headline {
                HStack(spacing: 0) {
                    raised(headline.left, size: height * 0.62, weight: .bold)
                    Spacer(minLength: 0)
                    raised(headline.right, size: height * 0.36, weight: .semibold)
                }
                .padding(.leading, unit * 0.05)
                .padding(.trailing, unit * 0.045)
            }
        }
        .frame(width: size.width, height: height)
        .offset(y: lipHeight)
    }

    /// Letters of the same plastic: bright on top, with a shadow below.
    private func raised(_ text: String, size: CGFloat, weight: Font.Weight) -> some View {
        Text(verbatim: text)
            .font(.system(size: size, weight: weight).width(.expanded))
            .foregroundStyle(.white.opacity(0.78))
            .shadow(color: .black.opacity(0.55), radius: size * 0.03, x: 0, y: size * 0.05)
            .lineLimit(1)
            .fixedSize()
    }

    /// Lit on its outer edge, with the narrow gaps the mould leaves.
    private func lip(height: CGFloat, isTop: Bool) -> some View {
        ZStack {
            PlasticFill(plastic: plastic, isRaised: isTop)
            LinearGradient(
                stops: [
                    .init(color: isTop ? shine : .clear, location: 0),
                    .init(color: .clear, location: 0.3),
                    .init(color: .clear, location: 0.7),
                    .init(color: shade, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            ForEach([0.1, 0.37, 0.63, 0.9], id: \.self) { along in
                HStack(spacing: 0) {
                    Rectangle().fill(shade)
                    Rectangle().fill(shine.opacity(0.6))
                }
                .frame(width: unit * 0.005, height: height)
                .position(x: size.width * along, y: height / 2)
            }
        }
        .frame(width: size.width, height: height)
    }

    /// The side that opens, set back in the middle for a thumb.
    private var openingLip: some View {
        ZStack {
            PlasticFill(plastic: plastic)
            LinearGradient(
                stops: [
                    .init(color: shade, location: 0),
                    .init(color: .clear, location: 0.4),
                    .init(color: shine.opacity(0.7), location: 0.85),
                    .init(color: shine.opacity(0.2), location: 1),
                ],
                startPoint: hinge ? .leading : .trailing, endPoint: hinge ? .trailing : .leading
            )
            UnevenRoundedRectangle(
                topLeadingRadius: hinge ? openingWidth * 0.4 : 0, bottomLeadingRadius: hinge ? openingWidth * 0.4 : 0,
                bottomTrailingRadius: hinge ? 0 : openingWidth * 0.4, topTrailingRadius: hinge ? 0 : openingWidth * 0.4
            )
            .fill(shade)
            .frame(width: openingWidth * 0.55, height: size.height * GamePackaging.thumbRecess)
            .frame(maxWidth: .infinity, alignment: hinge ? .trailing : .leading)
        }
        .frame(width: openingWidth, height: size.height)
        .offset(x: hinge ? rect.maxX : 0)
    }
}

/// The thickness of a DVD case: two shells that close on each other.
struct KeepCaseEdge: View {
    let plastic: GamePackaging.Plastic
    let isUpright: Bool
    let size: CGSize

    private var isLight: Bool { plastic != .black }

    var body: some View {
        let (start, end): (UnitPoint, UnitPoint) = isUpright ? (.leading, .trailing) : (.top, .bottom)
        ZStack {
            PlasticFill(plastic: plastic)
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(isLight ? 0.5 : 0.22), location: 0),
                    .init(color: .white.opacity(isLight ? 0.15 : 0.07), location: 0.12),
                    .init(color: .clear, location: 0.46),
                    .init(color: .black.opacity(isLight ? 0.35 : 0.8), location: 0.48),
                    .init(color: .black.opacity(isLight ? 0.35 : 0.8), location: 0.52),
                    .init(color: .white.opacity(isLight ? 0.5 : 0.2), location: 0.54),
                    .init(color: .clear, location: 0.66),
                    .init(color: .black.opacity(isLight ? 0.12 : 0.3), location: 1),
                ],
                startPoint: start, endPoint: end
            )
            if isUpright { thumbRecess }
        }
    }

    private var thumbRecess: some View {
        RoundedRectangle(cornerRadius: size.width * 0.12, style: .continuous)
            .fill(LinearGradient(
                colors: [.black.opacity(isLight ? 0.3 : 0.65), .black.opacity(isLight ? 0.08 : 0.25)],
                startPoint: .top, endPoint: .bottom
            ))
            .frame(width: size.width * 0.62, height: size.height * GamePackaging.thumbRecess)
    }
}

/// What shows of a video tape's kind of case: a broad soft border, the film
/// welded along it, and the fold it opens at.
struct ClamshellDetails: View {
    let plastic: GamePackaging.Plastic
    let rect: CGRect
    let size: CGSize
    let unit: CGFloat
    /// The spine is on the left; from behind, on the right.
    let hinge: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            SleeveShade(rect: rect, reach: unit * 0.006, hinge: hinge)
            border
            weld
            fold
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// Past the spine's side, where the shell goes on.
    private var open: CGRect {
        let past = unit * 0.1
        return CGRect(x: hinge ? -past : 0, y: 0, width: size.width + past, height: size.height)
    }

    /// Soft plastic has no sharp edge: light fades over the whole of it.
    private var border: some View {
        let shape = RoundedRectangle(cornerRadius: unit * 0.026, style: .continuous)
        return shape
            .strokeBorder(
                LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.1), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                lineWidth: unit * 0.008
            )
            .blur(radius: unit * 0.002)
            .frame(width: open.width, height: open.height)
            .offset(x: open.minX)
    }

    /// The film's rim, pressed flat into the shell around the sleeve.
    private var weld: some View {
        let gap = unit * 0.007
        let past = unit * 0.1
        return ZStack {
            Rectangle().strokeBorder(.black.opacity(0.6), lineWidth: unit * 0.004)
            Rectangle().inset(by: unit * 0.003).strokeBorder(.white.opacity(0.2), lineWidth: unit * 0.0025)
        }
        .frame(width: rect.width + gap + past, height: rect.height + 2 * gap)
        .offset(x: hinge ? -past : rect.minX - gap, y: rect.minY - gap)
    }

    /// A groove down the whole height, beside the spine.
    private var fold: some View {
        let width = unit * 0.05
        return LinearGradient(
            stops: [
                .init(color: .white.opacity(0.05), location: 0),
                .init(color: .white.opacity(0.24), location: 0.14),
                .init(color: .white.opacity(0.05), location: 0.34),
                .init(color: .black.opacity(0.4), location: 0.52),
                .init(color: .black.opacity(0.3), location: 0.6),
                .init(color: .white.opacity(0.24), location: 0.72),
                .init(color: .clear, location: 1),
            ],
            startPoint: hinge ? .leading : .trailing, endPoint: hinge ? .trailing : .leading
        )
        .frame(width: width, height: size.height)
        .offset(x: hinge ? 0 : size.width - width)
    }
}

/// The thickness of a clamshell: one half closes over the other, which is set
/// back, and two catches hold them.
struct ClamshellEdge: View {
    let plastic: GamePackaging.Plastic
    let isUpright: Bool
    let size: CGSize

    var body: some View {
        let (start, end): (UnitPoint, UnitPoint) = isUpright ? (.leading, .trailing) : (.top, .bottom)
        ZStack {
            PlasticFill(plastic: plastic)
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.24), location: 0),
                    .init(color: .white.opacity(0.09), location: 0.08),
                    .init(color: .white.opacity(0.04), location: 0.5),
                    .init(color: .white.opacity(0.2), location: 0.55),
                    .init(color: .black.opacity(0.85), location: 0.57),
                    .init(color: .black.opacity(0.5), location: 0.62),
                    .init(color: .black.opacity(0.2), location: 0.7),
                    .init(color: .clear, location: 0.92),
                    .init(color: .white.opacity(0.14), location: 1),
                ],
                startPoint: start, endPoint: end
            )
            if isUpright { catches }
        }
    }

    private var catches: some View {
        ForEach([0.27, 0.73], id: \.self) { along in
            RoundedRectangle(cornerRadius: size.width * 0.05, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.27), Color(white: 0.15)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: size.width * 0.05, style: .continuous).strokeBorder(.black.opacity(0.6), lineWidth: size.width * 0.02))
                .frame(width: size.width * 0.32, height: size.height * 0.085)
                .position(x: size.width * 0.58, y: size.height * along)
        }
    }
}
