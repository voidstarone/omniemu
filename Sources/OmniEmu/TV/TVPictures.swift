import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Draws what the TV shows as Home does. Sizes are in points.
@MainActor
protocol TVPictureDrawing: AnyObject {
    /// The game's box with `BoxStill.margin` around it.
    func cover(of game: GameDefinition, height: CGFloat, scale: CGFloat) async -> Data?
    /// The wide card of a game that was played.
    func card(of game: GameDefinition, scale: CGFloat) async -> Data?
    /// What is behind the text on a game's page.
    func backdrop(of game: GameDefinition, size: CGSize, scale: CGFloat) async -> Data?
}

@MainActor
final class TVPicturesImpl: TVPictureDrawing {
    private let model: HomeModel

    init(model: HomeModel) {
        self.model = model
    }

    func cover(of game: GameDefinition, height: CGFloat, scale: CGFloat) async -> Data? {
        let cover = await model.artwork.image(for: game)
        return await TVPicture.encode(still(of: game, cover: cover, height: height, scale: scale)?.image, as: .png)
    }

    func card(of game: GameDefinition, scale: CGFloat) async -> Data? {
        let cover = await model.artwork.image(for: game)
        let still = await still(of: game, cover: cover, height: HomeRecentCardFace<EmptyView>.coverHeight, scale: scale)
        let picture = await model.pictures.backdrop(for: game)
        let width = still.map { CGFloat($0.image.width) / $0.scale - 2 * BoxStill.margin } ?? 0
        return await TVPicture.draw(HomeRecentCardFace(
            title: game.displayTitle, played: model.history.lastPlayed[game.id], picture: picture, fallback: cover,
            cover: BoxStillView(still: still, size: CGSize(width: width, height: HomeRecentCardFace<EmptyView>.coverHeight))
        ), scale: scale, as: .png)
    }

    func backdrop(of game: GameDefinition, size: CGSize, scale: CGFloat) async -> Data? {
        let picture = await model.pictures.backdrop(for: game)
        let cover = picture == nil ? await model.artwork.image(for: game) : nil
        return await TVPicture.draw(
            GamePageBackdrop(picture: picture, cover: cover, size: size).background(HomeColors.background), scale: scale, as: .jpeg
        )
    }

    private func still(of game: GameDefinition, cover: NSImage?, height: CGFloat, scale: CGFloat) async -> BoxStill? {
        let packaging = model.packaging(for: game, cover: cover)
        let aspect = packaging.aspect(aroundCover: GamePageLayout.aspect(of: cover?.size))
        return await model.boxStills.still(for: BoxStillRequest(
            cover: cover, packaging: packaging, title: game.displayTitle, size: CGSize(width: height * aspect, height: height),
            cornerRadius: height > 100 ? 5 : 3, scale: scale, colorScheme: .dark
        ))
    }
}

/// Turns a view into a file for the TV.
enum TVPicture {
    @MainActor
    static func draw(_ view: some View, scale: CGFloat, as type: UTType) async -> Data? {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = scale
        return await encode(renderer.cgImage, as: type)
    }

    static func encode(_ image: CGImage?, as type: UTType) async -> Data? {
        guard let image else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            return CGImageDestinationFinalize(destination) ? data as Data : nil
        }.value
    }
}
