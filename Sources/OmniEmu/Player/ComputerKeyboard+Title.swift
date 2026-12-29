import Foundation
import PlayerControl

extension ComputerKeyboard {
    /// What to call it on screen.
    var title: String {
        switch self {
        case .builtIn: String(localized: "Built-in Keyboard")
        case .external(let name): name
        }
    }
}
