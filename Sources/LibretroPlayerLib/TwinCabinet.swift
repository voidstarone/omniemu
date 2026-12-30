import CoreGraphics

/// A picture of a cabinet with an opening for each player's screen. Sizes
/// are in the units of the script that renders it.
public struct TwinCabinetArt: CabinetArt {
    public let name: String
    let size: CGSize
    /// Of one screen, a slight edge of which the cabinet covers.
    let screen: CGSize
    /// From the middle of the picture, to the left and to the right.
    let screenOffset: Double
    /// How far below the middle of the picture the screens are.
    let screenDrop: Double
    let marquee: MarqueePlace
    /// From the middle of the picture to that of each player's own marquee; 0
    /// for one across both.
    let marqueeOffset: Double
    public let coinPanel: CoinPanel?
    public var slotPicture: String? { nil }
    /// In the order they are drawn in.
    let movingParts: [any MovingPart]
    public var hasWheel: Bool { movingParts.contains { $0 is SteeringWheelPart } }
    /// How much of the height must be in view, for the controls to be.
    let leastHeight: Double

    /// See Scripts/cabinet-art/build_twin_shooter.py.
    static let twinShooter = TwinCabinetArt(
        name: "twin_shooter", size: CGSize(width: 19.2, height: 16), screen: CGSize(width: 7.6, height: 5.7),
        screenOffset: 5, screenDrop: 0.35, marquee: MarqueePlace(drop: -4.92, height: 0.62, width: 16), marqueeOffset: 0,
        coinPanel: CoinPanel(
            offsets: [-0.86, 0.86], drop: 4.55, lens: CGSize(width: 0.72, height: 1.12), lensShift: 0.07,
            reach: CGSize(width: 0.85, height: 1.25), heading: CGRect(x: -1.45, y: 3.58, width: 2.9, height: 0.16)
        ),
        movingParts: [], leastHeight: 10.7
    )
    /// See Scripts/cabinet-art/build_twin_racer.py and build_twin_racer_parts.py.
    static let twinRacer = TwinCabinetArt(
        name: "twin_racer", size: CGSize(width: 19.2, height: 16), screen: CGSize(width: 7.6, height: 5.7),
        screenOffset: 4.8, screenDrop: -0.75, marquee: MarqueePlace(drop: -4.97, height: 0.6, width: 5.2), marqueeOffset: 4.89,
        coinPanel: nil,
        movingParts: [
            GearStickPart(
                name: "twin_racer_stick", offset: 4.8, frame: CGRect(x: 2.4, y: 3.95, width: 1.15, height: 1.6), poses: 7
            ),
            SteeringWheelPart(
                name: "twin_racer_wheel", offset: 4.8, drop: 4.7, size: 4.4, depth: 3.55, tilt: 24 * .pi / 180,
                cameraDistance: 34, lock: DrivingWheel.lock * .pi / 180
            ),
        ],
        leastHeight: 10.7
    )
    static let all = [twinShooter, twinRacer]

    public func framing(for seat: PlayerSeat, coinSlots: Int) -> (any CabinetFraming)? {
        seat.index.map { TwinCabinetFramingImpl(art: self, seat: seat, player: $0) }
    }
}

/// The player's half of a cabinet, zoomed in as far as it fits, with the
/// game on its screen.
struct TwinCabinetFramingImpl: CabinetFraming {
    let twin: TwinCabinetArt
    let seat: PlayerSeat
    /// Counted from 0, from the left.
    let player: Int

    init(art: TwinCabinetArt, seat: PlayerSeat, player: Int) {
        twin = art
        self.seat = seat
        self.player = player
    }

    var art: any CabinetArt { twin }

    /// Points per unit.
    private func scale(in view: CGSize) -> Double {
        min(view.width / (twin.size.width * seat.width), view.height / twin.leastHeight)
    }

    /// The middle of the cabinet, where the two halves meet.
    private func middle(in view: CGSize) -> Double { seat.start == 0 ? view.width : 0 }

    /// Half of the cabinet is outside the view.
    func artPlacement(aspectRatio: Double, in view: CGSize) -> CabinetArtPlacement {
        let scale = scale(in: view)
        let size = CGSize(width: twin.size.width * scale, height: twin.size.height * scale)
        return CabinetArtPlacement(frame: CGRect(
            x: middle(in: view) - size.width / 2, y: (view.height - size.height) / 2, width: size.width, height: size.height
        ))
    }

    func placement(aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        guard view.width > 0, view.height > 0 else { return PicturePlacement(extent: SIMD2(1, 1)) }
        let fit = PictureFit.extent(aspectRatio: aspectRatio, width: twin.screen.width, height: twin.screen.height)
        return place(offset: twin.screenOffset, drop: twin.screenDrop, size: twin.screen, in: view, fit: fit)
    }

    /// The other player's is outside the view.
    func coinSlots(aspectRatio: Double, in view: CGSize) -> [CoinSlotPlacement] {
        twin.coinPanel.map {
            [CoinSlotPlacement(lens: place($0.lenses[player], in: view), target: place($0.targets[player], in: view))]
        } ?? []
    }

    func coinHeading(aspectRatio: Double, in view: CGSize) -> PicturePlacement? {
        twin.coinPanel.map { place($0.heading, in: view) }
    }

    func marquee(shape: Double, aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        let size = twin.marquee.size(shape: shape)
        return place(CGRect(
            x: side * twin.marqueeOffset - size.width / 2, y: twin.marquee.drop - size.height / 2,
            width: size.width, height: size.height
        ), in: view)
    }

    var partPictures: [String] { twin.movingParts.map { $0.picture(player: player) } }

    func parts(controls: CabinetControls, in view: CGSize) -> [CabinetPartPlacement] {
        let scale = scale(in: view), middle = middle(in: view)
        return twin.movingParts.map { part in
            let shape = part.shape(controls: controls, player: player), source = shape.source
            let sources: [SIMD2<Double>] = [
                SIMD2(source.minX, source.minY), SIMD2(source.maxX, source.minY),
                SIMD2(source.minX, source.maxY), SIMD2(source.maxX, source.maxY),
            ]
            return CabinetPartPlacement(picture: part.picture(player: player), corners: zip(shape.corners, sources).map {
                CabinetPartPlacement.Corner(
                    place: SIMD2((middle + $0.place.x * scale) / view.width * 2 - 1, $0.place.y * scale / view.height * 2),
                    distance: $0.distance, source: $1
                )
            })
        }
    }

    /// Of the picture's middle, that this player is at.
    private var side: Double { seat.start == 0 ? -1 : 1 }

    /// Something measured from the middle of the picture.
    private func place(_ rect: CGRect, in view: CGSize) -> PicturePlacement {
        let scale = scale(in: view)
        return PicturePlacement(
            center: SIMD2((middle(in: view) + rect.midX * scale) / view.width * 2 - 1, rect.midY * scale / view.height * 2),
            extent: SIMD2(rect.width * scale / view.width, rect.height * scale / view.height)
        )
    }

    /// Something on this player's side of the cabinet.
    private func place(
        offset: Double, drop: Double, size: CGSize, in view: CGSize, fit: SIMD2<Double>
    ) -> PicturePlacement {
        let scale = scale(in: view)
        let x = middle(in: view) + side * offset * scale
        return PicturePlacement(
            center: SIMD2(x / view.width * 2 - 1, drop * scale / view.height * 2),
            extent: SIMD2(size.width * scale / view.width, size.height * scale / view.height) * fit
        )
    }
}
