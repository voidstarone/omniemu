import AppKit
import IOSurface
import LibretroPlayerLib
import Metal
import PlayerControl
import QuartzCore

/// This player's part of the window that OmniEmu shows the game in: what is
/// drawn there, and what the keyboard and the mouse do.
@MainActor
final class GameScreen: PictureDuplicating {
    enum SetupError: LocalizedError {
        case notShared

        var errorDescription: String? { "macOS does not let OmniEmu show the game" }
    }

    /// For the window.
    let sharedLayer: SharedLayer
    var filter: PictureFilter {
        get { renderer.filter }
        set { renderer.filter = newValue }
    }
    /// Where the parts of the core's picture go.
    var arrangement: ScreenArrangement {
        get { renderer.arrangement }
        set { renderer.arrangement = newValue }
    }
    /// Shows finished pictures of another screen, with their size, instead of the game's own.
    var duplicates = false
    private var duplicateShape = 1.0
    /// The mouse stands in for a finger.
    var mouseTouches = true
    private var touches = TouchTracker()
    /// In points.
    private var size = CGSize.zero
    private var scale: CGFloat = 1
    private var held = KeysAndMouse()
    /// The mouse as a light gun: left button fires, right one reloads.
    private(set) var mouseGun = GunState()
    private var message: CATextLayer?
    private let renderer: MetalRenderer
    private let seat: PlayerSeat
    /// Holds on to what the window shows.
    private let sharing: LayerSharing

    init(renderer: MetalRenderer, seat: PlayerSeat, sharing: LayerSharing) throws {
        guard let id = sharing.share(renderer.layer) else { throw SetupError.notShared }
        self.renderer = renderer
        self.seat = seat
        self.sharing = sharing
        sharedLayer = seat.layer(contextID: id)
    }

    // MARK: - From the window

    func resize(to viewport: PlayerViewport) {
        size = seat.frame(in: CGRect(x: 0, y: 0, width: viewport.width, height: viewport.height)).size
        scale = viewport.scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.layer.frame = CGRect(origin: .zero, size: size)
        renderer.resize(to: CGSize(width: size.width * scale, height: size.height * scale), scale: scale)
        CATransaction.commit()
    }

    func take(_ input: HeldInput) {
        held.keys = input.keys
        held.keyboards = input.keyboards
        held.hold(input.mice)
        held.mouseButtons = input.mouseButtons
        mouseGun = seat.mouseGun(input)
        let click = mouseTouches && input.mouseButtons.contains(0) ? ScreenPoint(x: input.aimX, y: input.aimY) : nil
        touches.take(input.finger ?? click)
    }

    /// What the console's touch screen feels; call once per frame.
    func nextTouch(aspectRatio: Double) -> TouchState {
        isPlaced ? touches.nextFrame(arrangement, at: picturePlacement(aspectRatio: aspectRatio)) : TouchState()
    }

    func moveMouse(x: Double, y: Double) { held.motion.move(x: x, y: y) }
    func move(_ mouse: MouseID, x: Double, y: Double) { held.move(mouse, x: x, y: y) }

    /// What is held, and how the mouse moved since the last frame.
    func nextFrameInput() -> KeysAndMouse {
        held.nextFrame()
        return held
    }

    // MARK: - The picture

    func show(_ frame: VideoFrame, aspectRatio: Double) {
        if isPlaced { renderer.draw(frame, aspectRatio: aspectRatio) }
    }

    func show(_ surface: IOSurfaceRef, aspectRatio: Double) {
        if isPlaced { renderer.draw(surface, aspectRatio: aspectRatio) }
    }

    func duplicate(_ picture: MTLTexture, with commands: MTLCommandBuffer) {
        guard duplicates, isPlaced else { return }
        duplicateShape = Double(picture.width) / Double(picture.height)
        renderer.draw(picture, aspectRatio: duplicateShape, with: commands)
    }

    /// What is held here, as if it were on the screen that is duplicated.
    func inDuplicate(_ input: HeldInput) -> HeldInput {
        isPlaced ? input.seen(in: picturePlacement(aspectRatio: duplicateShape)) : input
    }

    /// The window tells its size only once it is open.
    private var isPlaced: Bool { size.width > 0 && size.height > 0 }

    func picturePlacement(aspectRatio: Double) -> PicturePlacement {
        renderer.placement(aspectRatio: aspectRatio, in: size)
    }

    /// Where a shot drops a coin, by player; none without a cabinet around the
    /// game.
    func coinTargets(aspectRatio: Double) -> [PicturePlacement] {
        isPlaced ? renderer.coinSlots(aspectRatio: aspectRatio, in: size).map(\.target) : []
    }
    var coinSlotGlow: [CoinSlots.Glow] {
        get { renderer.coinSlotGlow }
        set { renderer.coinSlotGlow = newValue }
    }
    /// How the player holds the controls that the cabinet shows.
    var controls: CabinetControls {
        get { renderer.controls }
        set { renderer.controls = newValue }
    }
    /// Nil without a cabinet that has coin slots.
    var coinPanel: CoinPanel? { renderer.coinPanel }
    func show(coinPrint: CGImage) { renderer.show(coinPrint: coinPrint) }
    func show(_ prints: CabinetPrints) { renderer.show(prints) }

    /// Shows a short note over the game.
    func flash(_ text: String, for duration: Duration = .seconds(2)) {
        message?.removeFromSuperlayer()
        let note = CATextLayer()
        note.string = text
        note.fontSize = 22
        note.alignmentMode = .center
        note.cornerRadius = 8
        note.foregroundColor = NSColor.white.cgColor
        note.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        note.contentsScale = scale
        let width = max(520, note.preferredFrameSize().width + 32)
        note.frame = CGRect(x: (size.width - width) / 2, y: 40, width: width, height: 32)
        renderer.layer.addSublayer(note)
        message = note
        Task { [weak note] in
            try? await Task.sleep(for: duration)
            note?.removeFromSuperlayer()
        }
    }
}
