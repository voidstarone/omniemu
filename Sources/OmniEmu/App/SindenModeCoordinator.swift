import Foundation

/// Sinden mode: a settings toggle under which light gun games get the white
/// tracking border overlay. Owns the border helper (from launch on), keeps
/// the Game menu status in step and persists the Game-menu/cabinet toggle.
@MainActor
final class SindenModeCoordinator {
    private let status: SindenStatusDisplay
    private let makeOverlay: @MainActor (Double) -> SindenBorderShowing
    private let save: (AppConfig) throws -> Void
    /// The border helper; nil until the app has launched.
    private var overlay: SindenBorderShowing?

    /// `makeOverlay` creates the border helper client at a thickness.
    init(
        status: SindenStatusDisplay,
        makeOverlay: @escaping @MainActor (Double) -> SindenBorderShowing,
        save: @escaping (AppConfig) throws -> Void
    ) {
        self.status = status
        self.makeOverlay = makeOverlay
        self.save = save
    }

    /// Launch step: creates the border helper client at the configured
    /// thickness and shows the mode in the menu.
    func start(with config: AppConfig) {
        startOverlay(for: config)
        showStatus(for: config)
    }

    /// Only with light guns: without them nothing asks for a border.
    private func startOverlay(for config: AppConfig) {
        guard overlay == nil, config.usesLightGuns else { return }
        overlay = makeOverlay(AppConfigChanges.sinden(config).borderThickness)
    }

    /// The one Sinden mode switch behind the Game menu and cabinet toggles.
    /// Persists the flip (a failed save is logged; the mode still applies
    /// for this session), refreshes the overlay for immediate feedback and
    /// the menu. Returns the updated config.
    func toggle(_ config: AppConfig) -> AppConfig {
        var updated = config
        updated.sindenBorder = SindenModeToggle.toggled(config.sindenBorder)
        do {
            try save(updated)
        } catch {
            NSLog("OmniEmu: failed to save Sinden mode toggle: %@", error.localizedDescription)
        }
        refreshOverlay(for: updated)
        showStatus(for: updated)
        return updated
    }

    /// A Preferences save: a new thickness reaches a visible border now.
    func configChanged(from previous: AppConfig, to next: AppConfig) {
        if AppConfigChanges.sindenThicknessChanged(previous, next) {
            overlay?.updateThickness(AppConfigChanges.sinden(next).borderThickness)
        }
        startOverlay(for: next)
        showStatus(for: next)
    }

    /// Light gun games get the border while the mode is on. The helper
    /// overlays fullscreen games and fits windowed ones; without a process
    /// it goes around the screen.
    func gameDidLaunch(_ game: GameDefinition, pid: Int32?, config: AppConfig?) {
        if game.isLightGun, let config, AppConfigChanges.sinden(config).enabled {
            overlay?.show(pid: pid)
        }
    }

    func gameEnded() {
        overlay?.hide()
    }

    /// Stops the border helper so the overlay never outlives OmniEmu.
    func shutdown() {
        overlay?.shutdown()
    }

    private func refreshOverlay(for config: AppConfig) {
        if AppConfigChanges.sinden(config).enabled {
            overlay?.show(pid: nil)
        } else {
            overlay?.hide()
        }
    }

    private func showStatus(for config: AppConfig) {
        status.showSindenMode(enabled: AppConfigChanges.sinden(config).enabled)
    }
}
