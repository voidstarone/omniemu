import SwiftUI

/// The library as shelves, one per console, with the page of the clicked
/// game over them, or over the grid behind this view.
struct HomeView: View {
    nonisolated static let space = "home"

    let model: HomeModel

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                if model.showsShelves {
                    HomeShelvesView(model: model)
                        .background(HomeColors.background)
                        .allowsHitTesting(model.openGame == nil)
                        .accessibilityHidden(model.openGame != nil)
                }
                if let page = model.page, let game = model.game(on: page) {
                    GamePageView(model: model, page: page, game: game, layout: GamePageLayout(size: geometry.size))
                        .id(page.id)
                        .allowsHitTesting(page.hasLanded && page.stage != .leaving)
                }
            }
            .coordinateSpace(.named(Self.space))
        }
        .clipped()
    }
}

private struct HomeShelvesView: View {
    let model: HomeModel

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 34) {
                ForEach(model.shelves) { shelf in
                    HomeShelfView(model: model, shelf: shelf)
                }
            }
            .padding(.vertical, 24)
        }
    }
}

struct HomeShelfView: View {
    /// Of the usual size.
    static let coverHeight: CGFloat = 170
    static let margin: CGFloat = 24

    let model: HomeModel
    let shelf: HomeShelf

    /// What the steps to playing depend on.
    private struct Lookup: Equatable {
        let revision: Int
        let needsPlayer: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeSectionHeader(title: shelf.title, count: shelf.games.isEmpty ? nil : shelf.games.count)
                .padding(.horizontal, Self.margin)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 18) {
                    HomeSetupCards(model: model, shelf: shelf)
                    ForEach(shelf.games) { game in
                        HomeTileView(model: model, game: game, tileID: "\(shelf.id)/\(game.id)", style: shelf.style)
                    }
                }
                .padding(.horizontal, Self.margin)
                // Room for the shadows and the lift under the pointer.
                .padding(.vertical, 8)
            }
            .scrollClipDisabled()
        }
        .task(id: Lookup(revision: model.setupPrompts.revision, needsPlayer: shelf.needsPlayer)) {
            await model.setupPrompts.lookUp(shelf)
        }
    }
}

/// A bold title with a quiet count, above a hairline.
struct HomeSectionHeader: View {
    let title: String
    let count: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.system(size: 17, weight: .bold))
                if let count {
                    Text(count, format: .number)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            Rectangle().fill(HomeColors.hairline).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A game on a shelf. Remembers where its cover is, for the flight to the
/// page.
private struct HomeTileView: View {
    /// Not observed: it changes with every step of a scroll.
    private final class CoverFrame {
        var value = CGRect.zero
    }

    private struct Pictures {
        let cover: NSImage?
        /// The box is drawn once; only its picture scrolls.
        let still: BoxStill?
    }

    /// What the picture on the shelf depends on.
    private struct Look: Hashable {
        let gameID: String
        let title: String
        let artworkRevision: Int
        let coverHeight: CGFloat
        let showsBox: Bool
        let scale: CGFloat
        let colorScheme: ColorScheme
    }

    let model: HomeModel
    let game: GameDefinition
    let tileID: String
    let style: HomeShelf.Style

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var pictures = HeldPicture<Pictures>()
    /// Outlives the cover, so the shelf keeps its place without pictures.
    @State private var coverSize: CGSize?
    @State private var coverFrame = CoverFrame()
    @State private var isHovered = false

    var body: some View {
        Group {
            if model.launchesDirectly {
                tile
                    .onTapGesture(count: 2) { model.actions?.play(game) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.actions?.play(game) }
            } else {
                Button(action: open) { tile }.buttonStyle(.plain)
            }
        }
        .scaleEffect(isHovered ? 1.03 : 1)
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .onHover { isHovered = $0 }
        .opacity(game.available ? 1 : 0.35)
        .contextMenu { GameActionsMenu(actions: model.actions, game: game, openPage: open) }
        .accessibilityLabel(game.displayTitle)
        .task(id: look) { await loadStill() }
    }

    private var look: Look {
        Look(
            gameID: game.id, title: game.displayTitle, artworkRevision: model.artworkRevision, coverHeight: coverHeight,
            showsBox: model.showsBoxesIn3D, scale: displayScale, colorScheme: colorScheme
        )
    }

    private var coverHeight: CGFloat {
        let usual = switch style {
        case .covers: HomeShelfView.coverHeight
        case .recent: HomeRecentCardFace<EmptyView>.coverHeight
        }
        return usual * model.tileScale
    }

    private func loadStill() async {
        guard model.showsPictures else { return }
        // The picture there is does while the size is being changed.
        if pictures.value != nil { try? await Task.sleep(for: .milliseconds(150)) }
        guard !Task.isCancelled else { return }
        model.hold(pictures)
        let cover = await model.artwork.image(for: game)
        guard !Task.isCancelled else { return }
        let still = await model.boxStills.still(for: BoxStillRequest(
            cover: cover, packaging: model.packaging(for: game, cover: cover), title: game.displayTitle,
            size: boxSize(aroundCoverOf: cover?.size), cornerRadius: style == .covers ? 5 : 3, scale: displayScale,
            colorScheme: colorScheme
        ))
        guard !Task.isCancelled, model.showsPictures else { return }
        // Together: the tile is as wide as the cover makes it.
        coverSize = cover?.size
        pictures.value = Pictures(cover: cover, still: still)
    }

    private func boxSize(aroundCoverOf size: CGSize?) -> CGSize {
        let aspect = model.packaging(for: game, coverSize: size).aspect(aroundCover: GamePageLayout.aspect(of: size))
        return CGSize(width: coverHeight * aspect, height: coverHeight)
    }

    @ViewBuilder private var tile: some View {
        switch style {
        case .covers:
            HomeCoverTile(game: game, cover: coverView)
        case .recent:
            HomeRecentCard(model: model, game: game, fallback: pictures.value?.cover, cover: coverView)
        }
    }

    private var coverView: some View {
        BoxStillView(still: pictures.value?.still, size: boxSize(aroundCoverOf: coverSize))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(HomeView.space)) } action: { coverFrame.value = $0 }
            // Off the shelf while it is on its page.
            .opacity(model.page?.tileID == tileID ? 0 : 1)
    }

    private func open() {
        model.open(game, tileID: tileID, source: coverFrame.value, cover: pictures.value?.cover)
    }
}

private struct HomeCoverTile<Cover: View>: View {
    let game: GameDefinition
    let cover: Cover

    var body: some View {
        cover
            .padding(.bottom, 48)
            // As wide as the cover, whatever the title's length.
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(game.displayTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if game.isFavorite {
                            Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(HomeColors.star)
                        }
                    }
                    Text(game.year ?? " ").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(height: 38, alignment: .top)
            }
            .contentShape(Rectangle())
    }
}

/// A picture of the game with its cover, title and when it was played.
private struct HomeRecentCard<Cover: View>: View {
    let model: HomeModel
    let game: GameDefinition
    /// Shown blurred while there is no picture.
    let fallback: NSImage?
    let cover: Cover

    private struct Request: Equatable {
        let gameID: String
        let revision: Int
    }

    @State private var picture = HeldPicture<NSImage>()

    var body: some View {
        HomeRecentCardFace(
            title: game.displayTitle, played: model.lastPlayed[game.id], picture: picture.value, fallback: fallback, cover: cover,
            scale: model.tileScale
        )
        .contentShape(Rectangle())
        .task(id: Request(gameID: game.id, revision: model.mediaRevision)) {
            guard model.showsPictures else { return }
            model.hold(picture)
            let found = await model.pictures.backdrop(for: game)
            guard !Task.isCancelled, model.showsPictures else { return }
            picture.value = found
        }
    }
}

/// What the card looks like, for the TV as well.
struct HomeRecentCardFace<Cover: View>: View {
    static var coverHeight: CGFloat { 52 }

    let title: String
    let played: Date?
    let picture: NSImage?
    /// Shown blurred while there is no picture.
    let fallback: NSImage?
    let cover: Cover
    /// Of the card; the text stays readable.
    var scale: CGFloat = 1

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GameBackdropView(picture: picture, cover: fallback)
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 9) {
                cover
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if let played {
                        Text(played, format: .relative(presentation: .named))
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
            .padding(12 * min(1, scale))
        }
        .frame(width: 252 * scale, height: 140 * scale)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        // The text is on the picture's dark end.
        .environment(\.colorScheme, .dark)
    }
}

/// Box art, or the title on a plain cover while there is none.
struct GameCoverView: View {
    let image: NSImage?
    let title: String
    let cornerRadius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                HomeColors.plainCover.overlay {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.4)
                        .padding(8)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Fills its area with a picture of the game, or with its cover beyond
/// recognition.
struct GameBackdropView: View {
    let picture: NSImage?
    let cover: NSImage?

    var body: some View {
        HomeColors.backdrop
            .overlay {
                if let picture {
                    Image(nsImage: picture).resizable().interpolation(.high).scaledToFill()
                } else if let cover {
                    Image(nsImage: cover).resizable().scaledToFill().blur(radius: 30).opacity(0.6)
                }
            }
            .clipped()
    }
}

/// What can be done with a game on a shelf.
struct GameActionsMenu: View {
    let actions: HomeActions?
    let game: GameDefinition
    let openPage: () -> Void

    var body: some View {
        Button(String(localized: "Show Game Page"), action: openPage)
        Button(String(localized: "Launch Game")) { actions?.play(game) }
        if let linked = game.linkedVariant {
            Button(String(localized: "Launch with 2 Players")) { actions?.play(linked) }
        }
        Button(game.isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites")) {
            actions?.toggleFavorite(of: game)
        }
        Divider()
        Button(String(localized: "Get Info")) { actions?.showInfo(for: game) }
        Button(String(localized: "Show in Finder")) { actions?.reveal(game) }
            .disabled(actions?.canReveal(game) != true)
        Divider()
        Button(String(localized: "Remove from Library…")) { actions?.remove(game) }
    }
}
