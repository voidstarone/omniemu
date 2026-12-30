import CoreGraphics

/// A picture of a cabinet with one screen, which everybody plays at. Sizes
/// are in the units of the script that renders it, heights from the middle of
/// the picture downwards.
public struct SoloCabinetArt: CabinetArt {
    public let name: String
    let size: CGSize
    /// How far below the middle of the picture the screen is.
    let screenDrop: Double
    let screenHeight: Double
    /// The shapes the screen can take, width by height. The picture has the
    /// widest; the others leave out some at each side of the middle.
    let aspectRatios: ClosedRange<Double>
    /// How far from the middle that begins, and over how much it is hidden.
    let cutStart: Double
    let cutBlend: Double
    /// What must be in view at each side of the screen, and in height.
    let sideWidth: Double
    /// How much wider than the screen the panel is at each side.
    let hoodWidth: Double
    let leastHeight: Double
    public let coinPanel: CoinPanel?
    /// The slot for a cabinet that has as many as the game has use for. Nil when
    /// they are in the picture.
    private let slot: CoinSlotArt?
    public var slotPicture: String? { slot?.name }
    public var hasWheel: Bool { false }
    /// Words are never wider than the screen either.
    let marquee: MarqueePlace

    /// Played alone. See Scripts/cabinet-art/build_time_crisis.py.
    static let timeCrisis = SoloCabinetArt(
        name: "time_crisis", width: 17, aspectRatios: 4.0 / 3 ... 4.0 / 3, wordWidth: 5, slot: nil
    )
    /// Fits every game. See Scripts/cabinet-art/build_upright.py.
    static let upright = SoloCabinetArt(
        name: "upright", width: 18, aspectRatios: 3.0 / 4 ... 16.0 / 9, wordWidth: .infinity, slot: .usual
    )
    static let all = [timeCrisis, upright]

    /// All have the shape that Scripts/cabinet-art/upright.py gives them.
    private init(
        name: String, width: Double, aspectRatios: ClosedRange<Double>, wordWidth: Double, slot: CoinSlotArt?
    ) {
        self.name = name
        self.aspectRatios = aspectRatios
        marquee = MarqueePlace(drop: -4.17, height: 0.5, width: wordWidth)
        self.slot = slot
        size = CGSize(width: width, height: 11.8)
        screenDrop = -0.1
        screenHeight = 5.7
        cutStart = 1.3
        cutBlend = 0.5
        sideWidth = 1.2
        hoodWidth = 0.62
        leastHeight = 9.5
        coinPanel = CoinPanel(
            offsets: [0], drop: 3.96, lens: CGSize(width: 0.612, height: 0.952), lensShift: 0.06,
            reach: CGSize(width: 0.85, height: 0.95), heading: CGRect(x: -1.1, y: 3.12, width: 2.2, height: 0.14)
        )
    }

    public func framing(for seat: PlayerSeat, coinSlots: Int) -> (any CabinetFraming)? {
        seat == .sole ? SoloCabinetFramingImpl(solo: self, slotCount: coinSlots) : nil
    }

    /// The slots on a panel `width` wide: `count`, as far as there is room.
    /// Nil without any.
    func panel(slots count: Int, width: Double) -> CoinPanel? {
        guard let coinPanel, let slot else { return coinPanel }
        let count = min(count, Int(width / slot.least))
        guard count > 0 else { return nil }
        let gap = min(width / Double(count), slot.most)
        return coinPanel.with(offsets: (0 ..< count).map { (Double($0) - Double(count - 1) / 2) * gap })
    }

    /// Around the middle of a slot.
    func pictureFrame(ofSlotAt offset: Double) -> CGRect? { slot?.frame.offsetBy(dx: offset, dy: 0) }
}

/// The picture of one coin slot, with some of the panel around it. See
/// Scripts/cabinet-art/build_coin_slot.py.
struct CoinSlotArt: Sendable {
    let name: String
    /// Beside the slot's middle, and below that of the cabinet's picture.
    let frame: CGRect
    /// From one slot to the next. Closer, a shot could be at either.
    let least: Double
    let most: Double

    static let usual = CoinSlotArt(name: "coin_slot", frame: CGRect(x: -0.65, y: 3.26, width: 1.3, height: 1.5), least: 1.7, most: 2.2)
}

/// The cabinet made as wide as the game's picture needs, and zoomed in as far
/// as it fits.
struct SoloCabinetFramingImpl: CabinetFraming {
    let solo: SoloCabinetArt
    let slotCount: Int

    var art: any CabinetArt { solo }
    var partPictures: [String] { [] }

    func parts(controls: CabinetControls, in view: CGSize) -> [CabinetPartPlacement] { [] }

    func placement(aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        guard view.width > 0, view.height > 0 else { return PicturePlacement(extent: SIMD2(1, 1)) }
        let screen = CGSize(width: screenWidth(aspectRatio), height: solo.screenHeight)
        let fit = PictureFit.extent(aspectRatio: aspectRatio, width: screen.width, height: screen.height)
        let size = CGSize(width: screen.width * fit.x, height: screen.height * fit.y)
        return place(centered(size, drop: solo.screenDrop), aspectRatio, in: view)
    }

    func artPlacement(aspectRatio: Double, in view: CGSize) -> CabinetArtPlacement {
        let scale = scale(aspectRatio, in: view)
        let cut = (screenWidth(solo.aspectRatios.upperBound) - screenWidth(aspectRatio)) / 2
        let size = CGSize(width: (solo.size.width - cut * 2) * scale, height: solo.size.height * scale)
        return CabinetArtPlacement(
            frame: CGRect(
                x: (view.width - size.width) / 2, y: (view.height - size.height) / 2, width: size.width, height: size.height
            ),
            cut: CabinetCut(
                width: cut / solo.size.width, start: solo.cutStart / solo.size.width, blend: solo.cutBlend / solo.size.width
            )
        )
    }

    func coinSlots(aspectRatio: Double, in view: CGSize) -> [CoinSlotPlacement] {
        guard let panel = panel(aspectRatio) else { return [] }
        return panel.offsets.indices.map { slot in
            CoinSlotPlacement(
                lens: place(panel.lenses[slot], aspectRatio, in: view), target: place(panel.targets[slot], aspectRatio, in: view),
                picture: solo.pictureFrame(ofSlotAt: panel.offsets[slot]).map { place($0, aspectRatio, in: view) }
            )
        }
    }

    func coinHeading(aspectRatio: Double, in view: CGSize) -> PicturePlacement? {
        panel(aspectRatio).map { place($0.heading, aspectRatio, in: view) }
    }

    private func panel(_ aspectRatio: Double) -> CoinPanel? {
        solo.panel(slots: slotCount, width: screenWidth(aspectRatio) + solo.hoodWidth * 2)
    }

    func marquee(shape: Double, aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        let size = solo.marquee.size(shape: shape, within: screenWidth(aspectRatio))
        return place(centered(size, drop: solo.marquee.drop), aspectRatio, in: view)
    }

    /// A game of a shape the cabinet cannot take gets black bars.
    private func screenWidth(_ aspectRatio: Double) -> Double {
        solo.screenHeight * min(max(aspectRatio, solo.aspectRatios.lowerBound), solo.aspectRatios.upperBound)
    }

    /// Points per unit.
    private func scale(_ aspectRatio: Double, in view: CGSize) -> Double {
        min(view.width / (screenWidth(aspectRatio) + solo.sideWidth * 2), view.height / solo.leastHeight)
    }

    private func centered(_ size: CGSize, drop: Double) -> CGRect {
        CGRect(x: -size.width / 2, y: drop - size.height / 2, width: size.width, height: size.height)
    }

    /// Something measured from the middle of the picture, which is that of
    /// the view.
    private func place(_ rect: CGRect, _ aspectRatio: Double, in view: CGSize) -> PicturePlacement {
        let scale = scale(aspectRatio, in: view)
        return PicturePlacement(
            center: SIMD2(rect.midX * scale / view.width * 2, rect.midY * scale / view.height * 2),
            extent: SIMD2(rect.width * scale / view.width, rect.height * scale / view.height)
        )
    }
}
