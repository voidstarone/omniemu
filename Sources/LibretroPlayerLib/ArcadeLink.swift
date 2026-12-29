/// The cable between two arcade boards, each running in a player of its own.
public struct ArcadeLink: Equatable, Sendable {
    /// The switch that tells a board which side it is on, as MAME names it.
    public struct SideSwitch: Equatable, Sendable {
        let port: String
        let mask: UInt32

        /// Reads ":JVS_PLAYER1=16384".
        init?(_ text: String) {
            let parts = text.split(separator: "=", maxSplits: 1)
            // Goes into an XML file, so nothing else may pass for a name.
            guard parts.count == 2, let mask = UInt32(parts[1]),
                  parts[0].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_:.".contains($0)) }) else { return nil }
            port = String(parts[0])
            self.mask = mask
        }
    }

    private static let host = "127.0.0.1"

    let side: BoardSide
    let port: UInt16
    let sideSwitch: SideSwitch

    /// MAME's settings for its end of the cable.
    var settings: [(name: String, value: String)] {
        switch side {
        case .left: [("comm_localhost", Self.host), ("comm_localport", String(port)), ("comm_remotehost", "")]
        case .right: [("comm_localhost", ""), ("comm_remotehost", Self.host), ("comm_remoteport", String(port))]
        }
    }

    /// MAME's file of a machine's switches; nil where they stay as they are.
    func switches(of set: String) -> String? {
        guard side == .right else { return nil }
        return """
            <?xml version="1.0"?>
            <mameconfig version="10"><system name="\(set)"><input>
            <port tag="\(sideSwitch.port)" type="CONFIG" mask="\(sideSwitch.mask)" defvalue="0" value="\(sideSwitch.mask)" />
            </input></system></mameconfig>

            """
    }
}
