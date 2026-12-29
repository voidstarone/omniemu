/// How the boards of a linked game are joined, which depends on what emulates
/// them. Another way is another type, listed in `BoardLinks`.
public protocol BoardLink: Sendable {
    /// What asks for it on the command line, followed by its text.
    static var option: String { get }
    /// What that text looks like.
    static var usage: String { get }
    /// What it was made from.
    var text: String { get }

    /// Nil when the text is not understood.
    init?(_ text: String)

    /// Plugs one board's end of the cable in. Only this Mac may call.
    func connect(_ options: inout PlayerOptions, side: BoardSide, port: UInt16)
}

public enum BoardSide: Equatable, Sendable {
    /// Waits for the other board.
    case left
    case right

    /// Where what each board keeps to itself goes.
    var folder: String {
        switch self {
        case .left: "Left Cabinet"
        case .right: "Right Cabinet"
        }
    }
}

enum BoardLinks {
    static let all: [any BoardLink.Type] = [MAMEBoardLinkImpl.self, CoreOptionBoardLinkImpl.self]

    static func type(for option: String) -> (any BoardLink.Type)? { all.first { $0.option == option } }
}

/// MAME's: the boards talk through its network settings, and a switch on the
/// board tells it which one it is.
struct MAMEBoardLinkImpl: BoardLink {
    static let option = "--linked"
    static let usage = "<switch>=<mask>"

    let text: String
    private let sideSwitch: ArcadeLink.SideSwitch

    init?(_ text: String) {
        guard let sideSwitch = ArcadeLink.SideSwitch(text) else { return nil }
        self.text = text
        self.sideSwitch = sideSwitch
    }

    func connect(_ options: inout PlayerOptions, side: BoardSide, port: UInt16) {
        options.arcadeSet?.link = ArcadeLink(side: side, port: port, sideSwitch: sideSwitch)
    }
}

/// A core's that links by itself, given the board's number, from 1, and the
/// port in two of its options.
struct CoreOptionBoardLinkImpl: BoardLink {
    static let option = "--linked-options"
    static let usage = "<number option>=<port option>"

    let text: String
    private let number: String
    private let port: String

    init?(_ text: String) {
        let names = text.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
        guard names.count == 2, names.allSatisfy({ !$0.isEmpty }) else { return nil }
        self.text = text
        (number, port) = (names[0], names[1])
    }

    func connect(_ options: inout PlayerOptions, side: BoardSide, port: UInt16) {
        options.coreOptions[number] = side == .left ? "1" : "2"
        options.coreOptions[self.port] = String(port)
        // Such a core keeps the board's memory there, and that of a linked
        // board waits for the other one, so a board alone has its own too.
        options.systemDirectory.appendPathComponent(side.folder, isDirectory: true)
    }
}
