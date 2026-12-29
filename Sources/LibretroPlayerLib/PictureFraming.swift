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

/// A picture of a cabinet with an opening for each player's screen. Sizes
/// are in the units of the script that renders it.
public struct CabinetArt: Equatable, Sendable {
    /// What OmniEmu calls it, and the name of its file.
    public let name: String
    let size: CGSize
    /// Of one screen, a slight edge of which the cabinet covers.
    let screen: CGSize
    /// From the middle of the picture, to the left and to the right.
    let screenOffset: Double
    /// How far below the middle of the picture the screens are.
    let screenDrop: Double
    /// Each player's coin button: from the middle of the picture, below it,
    /// and how large. Nil on a cabinet that is not shot at.
    let coinButton: (offset: Double, drop: Double, radius: Double)?
    /// How much of the height must be in view, for the controls to be.
    let leastHeight: Double

    /// See Scripts/cabinet-art/build_twin_shooter.py.
    static let twinShooter = CabinetArt(
        name: "twin_shooter", size: CGSize(width: 19.2, height: 16), screen: CGSize(width: 7.6, height: 5.7),
        screenOffset: 5, screenDrop: 0.35, coinButton: (offset: 0.86, drop: 4.8, radius: 0.41), leastHeight: 10.7
    )
    /// See Scripts/cabinet-art/build_twin_racer.py.
    static let twinRacer = CabinetArt(
        name: "twin_racer", size: CGSize(width: 19.2, height: 16), screen: CGSize(width: 7.6, height: 5.7),
        screenOffset: 4.8, screenDrop: -0.75, coinButton: nil, leastHeight: 10.7
    )
    static let all = [twinShooter, twinRacer]

    /// Each has a name of its own.
    public static func == (one: CabinetArt, other: CabinetArt) -> Bool { one.name == other.name }
}

/// The player's half of a cabinet, zoomed in as far as it fits, with the
/// game on its screen.
public struct CabinetFramingImpl: PictureFraming {
    /// A button counts as hit a little beside it, as guns are never exact.
    private static let buttonMargin = 1.3

    public let art: CabinetArt
    let seat: PlayerSeat

    /// Points per unit.
    private func scale(in view: CGSize) -> Double {
        min(view.width / (art.size.width * seat.width), view.height / art.leastHeight)
    }

    /// The middle of the cabinet, where the two halves meet.
    private func middle(in view: CGSize) -> Double { seat.start == 0 ? view.width : 0 }

    /// Where the whole cabinet goes, half of it outside the view, with the
    /// origin at the top left.
    public func artFrame(in view: CGSize) -> CGRect {
        let scale = scale(in: view)
        let size = CGSize(width: art.size.width * scale, height: art.size.height * scale)
        return CGRect(
            x: middle(in: view) - size.width / 2, y: (view.height - size.height) / 2, width: size.width, height: size.height
        )
    }

    public func placement(aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        guard view.width > 0, view.height > 0 else { return PicturePlacement(extent: SIMD2(1, 1)) }
        let fit = PictureFit.extent(aspectRatio: aspectRatio, width: art.screen.width, height: art.screen.height)
        return place(offset: art.screenOffset, drop: art.screenDrop, size: art.screen, in: view, fit: fit)
    }

    /// This player's coin button, if there is one.
    public func coinButton(in view: CGSize) -> PicturePlacement? {
        art.coinButton.map {
            let size = CGSize(width: $0.radius * 2, height: $0.radius * 2)
            return place(offset: $0.offset, drop: $0.drop, size: size, in: view)
        }
    }

    /// Where shots count as at the button.
    public func coinTarget(in view: CGSize) -> PicturePlacement? {
        guard var target = coinButton(in: view) else { return nil }
        target.extent *= Self.buttonMargin
        return target
    }

    /// Something on this player's side of the cabinet.
    private func place(
        offset: Double, drop: Double, size: CGSize, in view: CGSize, fit: SIMD2<Double> = SIMD2(1, 1)
    ) -> PicturePlacement {
        let scale = scale(in: view)
        let side = seat.start == 0 ? -1.0 : 1.0
        let x = middle(in: view) + side * offset * scale
        return PicturePlacement(
            center: SIMD2(x / view.width * 2 - 1, drop * scale / view.height * 2),
            extent: SIMD2(size.width * scale / view.width, size.height * scale / view.height) * fit
        )
    }
}
