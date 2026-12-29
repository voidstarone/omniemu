import AppKit

/// Makes every open window light or dark, except those with a look of their
/// own.
@MainActor
protocol AppearanceSwitching: AnyObject {
    func use(_ mode: AppearanceMode)
}

@MainActor
final class AppearanceSwitcherImpl: AppearanceSwitching {
    /// The app, whose windows take over its appearance.
    private let target: NSAppearanceCustomization

    init(target: NSAppearanceCustomization) {
        self.target = target
    }

    func use(_ mode: AppearanceMode) {
        let appearance = mode.appearance
        // Setting it again would redraw every window for nothing.
        guard target.appearance?.name != appearance?.name else { return }
        target.appearance = appearance
    }
}

extension AppearanceMode {
    /// Nil inherits: for the app, what macOS is set to, also when that changes.
    var appearance: NSAppearance? {
        switch self {
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        case .automatic: nil
        }
    }
}
