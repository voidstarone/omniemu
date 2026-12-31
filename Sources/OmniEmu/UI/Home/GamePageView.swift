import SwiftUI

/// One game's page: its cover on the left; a picture of it behind the title,
/// the actions, the facts and the screenshots on the right.
struct GamePageView: View {
    let model: HomeModel
    let page: HomeModel.Page
    let game: GameDefinition
    let layout: GamePageLayout

    @State private var cover: NSImage?
    @State private var backdrop: NSImage?
    @State private var box = BoxPictures()
    @State private var outlook: GameOutlook?
    /// The request the scans in `box` answer.
    @State private var loadedScans: BoxScanRequest?

    private struct BoxScanRequest: Equatable {
        let isShown: Bool
        let revision: Int
        let backLayout: BoxBackLayout?
    }

    /// The page fades while its cover flies.
    private var isPresent: Bool { page.stage == .shown || page.stage == .zoomed }
    private var isZoomed: Bool { page.stage == .zoomed }
    private var isBehind: Bool { isZoomed || page.openScreen != nil }
    private var currentCover: NSImage? { cover ?? page.cover }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                HomeColors.background
                backdropView
                details
            }
            .blur(radius: isBehind ? 28 : 0)
            .overlay(HomeColors.zoomShade.opacity(isZoomed ? 1 : 0))
            .opacity(isPresent ? 1 : 0)
            .allowsHitTesting(!isBehind)
            .contentShape(Rectangle())
            .onTapGesture { if isZoomed { model.toggleZoom() } }
            flyingCover.allowsHitTesting(page.openScreen == nil)
            if let index = page.openScreen, page.screens.indices.contains(index) {
                ScreenshotViewer(model: model, screens: page.screens, index: index, size: layout.size)
                    .transition(.opacity)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .onAppear { model.pageAppeared() }
        .task(id: model.artworkRevision) { await loadCover() }
        .task(id: model.mediaRevision) { await loadPictures() }
        .task(id: boxScanRequest) { await loadBoxScans() }
        .task(id: game) { outlook = await model.outlook?.outlook(for: game) }
        .onChange(of: model.showsPictures) { if !model.showsPictures { dropPictures() } }
        .onChange(of: currentCover, initial: true) { box.edge = BoxPictures.edge(of: currentCover) }
    }

    @ViewBuilder private var flyingCover: some View {
        if model.showsBox(for: game) {
            FlyingBoxView(
                pictures: boxPictures, packaging: packaging, title: game.displayTitle, rect: coverRect, stage: page.stage, onClick: model.toggleZoom
            )
        } else {
            FlyingCoverView(
                image: currentCover, title: game.displayTitle, rect: coverRect, onClick: model.toggleZoom
            )
        }
    }

    private var packaging: GamePackaging { model.packaging(for: game, cover: currentCover) }

    private var boxPictures: BoxPictures {
        var pictures = box
        pictures.front = currentCover
        return pictures
    }

    /// The cover it was opened with stays, so the page keeps its shape.
    private func dropPictures() {
        cover = nil
        backdrop = nil
        box.back = nil
        box.spine = nil
    }

    private func loadCover() async {
        guard model.showsPictures else { return }
        let found = await model.artwork.image(for: game)
        guard !Task.isCancelled, model.showsPictures else { return }
        cover = found
    }

    private var boxScanRequest: BoxScanRequest {
        BoxScanRequest(
            isShown: model.showsBox(for: game), revision: model.mediaRevision,
            backLayout: packaging.backLayout(coverAspect: GamePageLayout.aspect(of: currentCover?.size))
        )
    }

    private func loadBoxScans() async {
        let request = boxScanRequest
        guard model.showsPictures, request.isShown, loadedScans != request else { return }
        let scans = await model.boxScans(for: game, backLayout: request.backLayout)
        guard !Task.isCancelled, model.showsPictures else { return }
        loadedScans = request
        withAnimation(.easeOut(duration: 0.25)) {
            box.back = scans?.back.flatMap(NSImage.init(data:))
            box.spine = scans?.spine.flatMap(NSImage.init(data:))
        }
    }

    private var coverRect: CGRect {
        let aspect = packaging.aspect(aroundCover: GamePageLayout.aspect(of: currentCover?.size))
        return switch page.stage {
        case .arriving, .leaving: page.source
        case .shown: layout.coverRect(aspect: aspect)
        case .zoomed: layout.zoomedCoverRect(aspect: aspect)
        }
    }

    private func loadPictures() async {
        guard model.showsPictures else { return }
        let found = await model.pictures.backdrop(for: game)
        guard !Task.isCancelled, model.showsPictures else { return }
        backdrop = found
        for await option in model.pictures.screens(for: game) {
            guard !Task.isCancelled else { return }
            guard let image = NSImage(data: option.data) else { continue }
            guard model.add(image, to: page.id) else { break }
        }
    }

    private var backdropView: some View {
        GamePageBackdrop(
            picture: backdrop, cover: currentCover, size: CGSize(width: layout.size.width, height: layout.backdropHeight)
        )
        .animation(.easeOut(duration: 0.3), value: backdrop)
        .accessibilityHidden(true)
    }

    // MARK: - Details

    private var details: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                Text(game.displayTitle)
                    .font(.system(size: 30, weight: .bold))
                    .shadow(color: HomeColors.titleGlow, radius: 6)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                GamePageButtons(model: model, game: game)
                facts
                if let outlook { GameOutlookBadge(outlook: outlook) }
                if let summary = model.summary(of: game) {
                    Text(summary)
                        .font(.system(size: 12.5))
                        .lineSpacing(3)
                        .foregroundStyle(HomeColors.summary)
                        .textSelection(.enabled)
                        .frame(maxWidth: 720, alignment: .leading)
                }
                if !page.screens.isEmpty { screenshots }
            }
            .padding(.top, layout.detailsTop)
            .padding(.bottom, GamePageLayout.margin)
            .padding(.trailing, GamePageLayout.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, layout.detailsLeading)
    }

    private var facts: some View {
        let columns = GamePageFacts.columns(for: game)
        return HStack(alignment: .top, spacing: 24) {
            ForEach(columns.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(columns[index], id: \.self) { Text($0).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 12.5, weight: .medium))
        .frame(maxWidth: 720)
    }

    private var screenshots: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeSectionHeader(title: String(localized: "Screenshots"), count: page.screens.count)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(page.screens.indices, id: \.self) { index in
                        Button { model.openScreen(index) } label: {
                            Image(nsImage: page.screens[index])
                                .resizable()
                                .scaledToFit()
                                .frame(height: 130)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Enlarge Screenshot"))
                        .accessibilityLabel(String(localized: "Enlarge Screenshot"))
                    }
                }
            }
        }
    }
}

/// Sharp at the top, softer behind the text, gone below it.
struct GamePageBackdrop: View {
    let picture: NSImage?
    let cover: NSImage?
    let size: CGSize

    var body: some View {
        ZStack {
            GameBackdropView(picture: picture, cover: cover)
            GameBackdropView(picture: picture, cover: cover)
                .blur(radius: 18)
                .mask(LinearGradient(
                    stops: [.init(color: .clear, location: 0.25), .init(color: .black, location: 0.6)],
                    startPoint: .top, endPoint: .bottom
                ))
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .overlay(HomeColors.backdropShade)
        .overlay(LinearGradient(
            stops: [.init(color: .clear, location: 0.2), .init(color: HomeColors.backdropFog, location: 0.5)],
            startPoint: .top, endPoint: .bottom
        ))
        .mask(LinearGradient(
            stops: [.init(color: .black, location: 0.35), .init(color: .clear, location: 1)],
            startPoint: .top, endPoint: .bottom
        ))
    }
}

/// The lines under the buttons. Pure, so the rules are testable.
enum GamePageFacts {
    /// What the game is on the left, how it runs here on the right.
    static func columns(for game: GameDefinition) -> [[String]] {
        [
            [game.year, game.publisher, game.genre],
            [
                game.consoleTitle,
                EmulatorBackend.backend(id: game.emulatorID)?.displayName ?? game.emulatorID,
                game.serial,
                game.players.map { String(localized: "\($0) players") },
            ],
        ].map { $0.compactMap { $0 }.filter { !$0.isEmpty } }
    }
}

private struct GamePageButtons: View {
    let model: HomeModel
    let game: GameDefinition

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { model.actions?.play(game) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "gamecontroller.fill")
                        Text(model.continuesSavedPlace(game) ? String(localized: "Continue") : String(localized: "Play"))
                        Text(game.consoleTitle).fontWeight(.regular).opacity(0.55).lineLimit(1)
                    }
                }
                if let linked = game.linkedVariant {
                    Button { model.actions?.play(linked) } label: {
                        Label(
                            model.continuesSavedPlace(linked)
                                ? String(localized: "Continue with 2 Players") : String(localized: "2 Players"),
                            systemImage: "person.2.fill"
                        )
                    }
                    .help(String(localized: "Runs two linked cabinets, one for each player."))
                }
            }
            .buttonStyle(CapsuleButtonStyle(isProminent: true))
            HStack(spacing: 8) {
                Button { model.actions?.toggleFavorite(of: game) } label: {
                    Label(String(localized: "Favorite"), systemImage: game.isFavorite ? "star.fill" : "star")
                }
                .accessibilityAddTraits(game.isFavorite ? .isSelected : [])
                Button { model.actions?.showInfo(for: game) } label: {
                    Label(String(localized: "Get Info"), systemImage: "info.circle")
                }
                Button { model.actions?.reveal(game) } label: {
                    Label(String(localized: "Show in Finder"), systemImage: "folder")
                }
                // The longest title, and the first to be cut in a small window.
                .labelStyle(.iconOnly)
                .help(String(localized: "Show in Finder"))
                .frame(width: 64)
                .disabled(model.actions?.canReveal(game) != true)
            }
            .buttonStyle(CapsuleButtonStyle(isProminent: false))
        }
        .frame(maxWidth: 560)
    }
}

/// Fills its share of the row: solid for the main action, glassy for others.
private struct CapsuleButtonStyle: ButtonStyle {
    let isProminent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(isProminent ? HomeColors.mainButtonText : HomeColors.buttonText)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: isProminent ? 34 : 30)
            .background(isProminent ? HomeColors.mainButton : HomeColors.button, in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.4)
    }
}

/// The cover, on its way or in place. It tilts with a drag.
private struct FlyingCoverView: View {
    private static let maximumTilt: Double = 40

    let image: NSImage?
    let title: String
    let rect: CGRect
    let onClick: () -> Void

    @State private var tilt = CGSize.zero

    var body: some View {
        GameCoverView(image: image, title: title, cornerRadius: 6)
            .frame(width: rect.width, height: rect.height)
            .rotation3DEffect(.degrees(Self.angle(tilt.width)), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(-Self.angle(tilt.height)), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .shadow(color: HomeColors.pageShadow, radius: 18, y: 8)
            .overlay(DragArea(onClick: onClick, onDrag: { tilt = $0 }, onDragEnd: { _ in
                withAnimation(.spring(duration: 0.5, bounce: 0.3)) { tilt = .zero }
            }))
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Enlarge Cover"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onClick() }
            .position(x: rect.midX, y: rect.midY)
    }

    private static func angle(_ distance: CGFloat) -> Double {
        min(max(Double(distance) / 5, -maximumTilt), maximumTilt)
    }
}
