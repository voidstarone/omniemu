import Foundation
import Network
import PlayerControl

/// The TV a game is played on instead of in OmniEmu's window.
public struct StreamDestination: Equatable, Sendable {
    public static let option = TVStream.option

    /// Its IPv4 address.
    public let address: String

    /// Takes the option out of `arguments`; nil when it is not there.
    public init?(takingFrom arguments: inout [String]) throws {
        guard let index = arguments.firstIndex(of: Self.option) else { return nil }
        guard arguments.indices.contains(index + 1) else { throw PlayerOptions.ParseError.missingValue(Self.option) }
        let address = arguments[index + 1]
        guard IPv4Address(address) != nil else { throw PlayerOptions.ParseError.malformed("\(Self.option) \(address)") }
        arguments.removeSubrange(index ... index + 1)
        self.address = address
    }
}
