import Foundation

/// A place for a game's pictures, each shown somewhere of its own.
enum MediaSlot: String, CaseIterable, Codable, Identifiable, Sendable {
    /// The cover, everywhere the game is listed.
    case boxFront
    /// The sides of the 3D box.
    case boxBack, boxSpine
    /// Cut up to fill the three above.
    case boxWrap
    /// Among the pictures on the game's page.
    case screenshots, titleScreen, flyer
    /// Behind the title on the game's page.
    case background

    var id: String { rawValue }

    var label: String {
        switch self {
        case .boxFront: String(localized: "Box front")
        case .boxBack: String(localized: "Box back")
        case .boxSpine: String(localized: "Box spine")
        case .boxWrap: String(localized: "Wraparound box art")
        case .screenshots: String(localized: "Screenshots")
        case .titleScreen: String(localized: "Title screen")
        case .flyer: String(localized: "Flyer")
        case .background: String(localized: "Background")
        }
    }

    /// The images sources offer that fill it by themselves.
    var kinds: Set<ArtworkKind> {
        switch self {
        case .boxFront: [.boxart, .poster, .icon]
        case .boxBack: [.boxBack]
        case .boxSpine: [.boxSpine]
        case .boxWrap: [.boxWrap]
        case .screenshots: [.snap]
        case .titleScreen: [.title]
        case .flyer: [.flyer]
        case .background: [.background]
        }
    }

    var holdsSeveral: Bool { self == .screenshots }

    /// A game always has a cover, and a wraparound is only ever put in by hand.
    var canBeLeftEmpty: Bool { self != .boxFront && self != .boxWrap }

    /// Where a picture for the slot shows the spine when it has it too; nil
    /// for pictures that never do. Seen from behind, the spine is on the right.
    var spineSide: BoxSeam.Side? {
        switch self {
        case .boxFront: .left
        case .boxBack: .right
        case .boxSpine, .boxWrap, .screenshots, .titleScreen, .flyer, .background: nil
        }
    }

    /// The slots shown as pictures on a game's page, in their order there.
    static let page: [MediaSlot] = [.screenshots, .titleScreen, .flyer]

    /// Where an image of the kind belongs.
    static func usual(for kind: ArtworkKind) -> MediaSlot {
        allCases.first { $0.kinds.contains(kind) } ?? .boxFront
    }
}
