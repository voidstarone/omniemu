import Foundation
import PlayerControl

extension ComputerSpeed {
    var title: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .i8086: "8086, 5 MHz"
        case .i286: "286, 12 MHz"
        case .i386: "386, 33 MHz"
        case .i486: "486, 33 MHz"
        case .i486DX2: "486, 66 MHz"
        case .pentium: "Pentium, 100 MHz"
        case .pentiumII: "Pentium II, 300 MHz"
        case .unlimited: String(localized: "Unlimited")
        }
    }
}
