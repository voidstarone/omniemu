import AppKit
import SwiftUI

/// What the TV needs to know to put a box together from pictures of its
/// sides. Lengths are per height of the box.
struct TVBoxShape: Equatable {
    let width: CGFloat
    let depth: CGFloat
    /// Of the front's four corners.
    let cornerRadius: CGFloat
    /// How black a side is that is seen edge on, from 0 to 1.
    let shade: Double

    var fields: [String] {
        ["box"] + [Double(width), Double(depth), Double(cornerRadius), shade].map { String(format: "%.4f", $0) }
    }
}

/// A side as the TV app asks for it.
enum TVBoxSide: String, CaseIterable {
    case front, back, spine, right, top, bottom
    /// What goes round the corners, where they are round.
    case corner

    var face: BoxGeometry.Face? {
        switch self {
        case .front: .front
        case .back: .back
        case .spine: .spine
        case .right: .right
        case .top: .top
        case .bottom: .bottom
        case .corner: nil
        }
    }
}

/// Draws the boxes the TV turns, as a game's page has them.
@MainActor
protocol TVBoxDrawing: AnyObject {
    /// Nil for a game that never came in a box, or when boxes are to stay flat.
    func shape(of game: GameDefinition) async -> TVBoxShape?
    /// - Parameter height: of the whole box, in points.
    func side(_ side: TVBoxSide, of game: GameDefinition, height: CGFloat, scale: CGFloat) async -> Data?
}

@MainActor
final class TVBoxesImpl: TVBoxDrawing {
    private struct Box {
        let pictures: BoxPictures
        let packaging: GamePackaging
        let shape: TVBoxShape
    }

    private let model: HomeModel

    init(model: HomeModel) {
        self.model = model
    }

    func shape(of game: GameDefinition) async -> TVBoxShape? { await box(of: game)?.shape }

    func side(_ side: TVBoxSide, of game: GameDefinition, height: CGFloat, scale: CGFloat) async -> Data? {
        guard let box = await box(of: game) else { return nil }
        let geometry = BoxGeometry(
            size: CGSize(width: height * box.shape.width, height: height), depth: height * box.shape.depth, yaw: 0, pitch: 0,
            cornerRadius: height * box.shape.cornerRadius
        )
        guard let face = side.face else {
            guard geometry.cornerRadius > 0 else { return nil }
            // Drawn out along the bend, it is the same all the way.
            let size = CGSize(width: geometry.depth, height: geometry.cornerRadius)
            return await TVPicture.draw(
                BlurayCaseEdge(part: .corner, size: size).frame(width: size.width, height: size.height), scale: scale, as: .png
            )
        }
        // The reflections stay where they are when the box rests, or rests the other way round.
        let light = PackagingLight(yaw: GamePackaging.restingYaw + (side == .back ? 180 : 0))
        return await TVPicture.draw(
            BoxFaceView(
                face: face, box: geometry, pictures: box.pictures, packaging: box.packaging, title: game.displayTitle, light: light
            ), scale: scale, as: .png
        )
    }

    private func box(of game: GameDefinition) async -> Box? {
        guard model.showsBox(for: game) else { return nil }
        let cover = await model.artwork.image(for: game)
        let packaging = model.packaging(for: game, cover: cover)
        let aspect = GamePageLayout.aspect(of: cover?.size)
        let scans = await model.boxScans(for: game, backLayout: packaging.backLayout(coverAspect: aspect))
        let pictures = BoxPictures(
            front: cover, back: scans?.back.flatMap(NSImage.init(data:)), spine: scans?.spine.flatMap(NSImage.init(data:)),
            edge: BoxPictures.edge(of: cover)
        )
        return Box(pictures: pictures, packaging: packaging, shape: TVBoxShape(
            width: packaging.aspect(aroundCover: aspect),
            depth: packaging.depth ?? BoxGeometry.depthRatio(spine: pictures.spine?.size),
            cornerRadius: packaging.cornerRadius * packaging.unit(height: 1), shade: packaging.shadeStrength
        ))
    }
}
