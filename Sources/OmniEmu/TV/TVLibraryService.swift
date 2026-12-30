import Foundation

/// Answers the TV app: the library, its pictures, and games to start.
@MainActor
final class TVLibraryService {
    /// What it asks of the library around it.
    struct Source {
        /// In the library's order.
        let games: @MainActor () -> [GameDefinition]
        let lastPlayed: @MainActor () -> [String: Date]
        let summary: @MainActor (GameDefinition) -> String?
        let continuesSavedPlace: @MainActor (GameDefinition) -> Bool
    }

    private static let heights: ClosedRange<CGFloat> = 40 ... 1080
    private static let widths: ClosedRange<CGFloat> = 40 ... 1920
    private static let scales: ClosedRange<CGFloat> = 1 ... 3

    private let server: TVServing
    private let approval: TVApproving
    private let source: Source
    private let pictures: TVPictureDrawing
    private let boxes: TVBoxDrawing
    private let player: TVPlaying
    private let menu: TVGameMenuing
    private let pads: TVPadsAnswering

    init(
        server: TVServing, approval: TVApproving, source: Source, pictures: TVPictureDrawing, boxes: TVBoxDrawing,
        player: TVPlaying, menu: TVGameMenuing, pads: TVPadsAnswering
    ) {
        self.server = server
        self.approval = approval
        self.source = source
        self.pictures = pictures
        self.boxes = boxes
        self.player = player
        self.menu = menu
        self.pads = pads
    }

    func setEnabled(_ isEnabled: Bool) {
        if isEnabled {
            server.start { [weak self] in await self?.answer($0) ?? TVResponse(status: .notFound) }
        } else {
            server.stop()
            pads.stop()
        }
    }

    func answer(_ request: TVRequest) async -> TVResponse {
        guard let key = request.key else { return TVResponse(status: .needsApproval) }
        guard approval.isApproved(key) else {
            if request.method == "POST", request.path == ["pair"] { approval.ask(for: key) }
            return TVResponse(status: approval.isRefused(key) ? .refused : .needsApproval)
        }
        switch (request.method, request.path.first, request.path.dropFirst().first) {
        case ("GET", "status", nil):
            return .lines([["revision", library.revision], ["play"] + player.state.fields])
        case ("GET", "library", nil):
            return .lines(library.lines)
        case (_, "menu", _):
            return await menu.answer(request).map(TVResponse.lines) ?? TVResponse(status: .notFound)
        case (_, "pads", _):
            return await pads.answer(request, from: key).map(TVResponse.lines) ?? TVResponse(status: .notFound)
        case ("GET", let kind?, let token?):
            guard let game = game(token) else { return TVResponse(status: .notFound) }
            return await answer(kind, about: game, side: request.path.dropFirst(2).first, query: request.query)
        case ("POST", "play", let token?):
            // The second button of a game with two linked boards.
            let isLinked = request.query["players"] == "2"
            guard let game = isLinked ? game(token)?.linkedVariant : game(token) else { return TVResponse(status: .notFound) }
            player.play(game, on: request.sender)
            return .lines([["play"] + player.state.fields])
        default:
            return TVResponse(status: .notFound)
        }
    }

    /// - Parameter side: of the box, for a picture of it.
    private func answer(_ kind: String, about game: GameDefinition, side: String?, query: [String: String]) async -> TVResponse {
        func number(_ name: String, in range: ClosedRange<CGFloat>) -> CGFloat {
            let value = query[name].flatMap(Double.init).map { CGFloat($0) } ?? range.lowerBound
            return value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
        }
        let scale = number("scale", in: Self.scales)
        let picture: Data?
        var type = "image/png"
        switch kind {
        case "game":
            return .lines(TVGamePage.lines(
                for: game, summary: source.summary(game), continues: source.continuesSavedPlace
            ))
        case "cover":
            picture = await pictures.cover(of: game, height: number("height", in: Self.heights), scale: scale)
        case "card":
            picture = await pictures.card(of: game, scale: scale)
        case "backdrop":
            type = "image/jpeg"
            let size = CGSize(width: number("width", in: Self.widths), height: number("height", in: Self.heights))
            picture = await pictures.backdrop(of: game, size: size, scale: scale)
        case "box":
            guard let side else {
                return await boxes.shape(of: game).map { .lines([$0.fields]) } ?? TVResponse(status: .notFound)
            }
            guard let side = TVBoxSide(rawValue: side) else { return TVResponse(status: .notFound) }
            picture = await boxes.side(side, of: game, height: number("height", in: Self.heights), scale: scale)
        default:
            picture = nil
        }
        return picture.map { TVResponse(status: .ok, type: type, body: $0) } ?? TVResponse(status: .notFound)
    }

    private var library: TVLibrary { TVLibrary(games: source.games(), lastPlayed: source.lastPlayed()) }

    private func game(_ token: String) -> GameDefinition? {
        source.games().first { TVLibrary.token(of: $0.id) == token }
    }
}

/// Whether TVs may ask at all.
@MainActor
protocol TVSwitch: AnyObject {
    var isOn: Bool { get set }
}

@MainActor
final class TVSwitchImpl: TVSwitch {
    static let defaultsKey = "TVLibraryEnabled"
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var isOn: Bool {
        get { defaults.bool(forKey: Self.defaultsKey) }
        set { defaults.set(newValue, forKey: Self.defaultsKey) }
    }
}
