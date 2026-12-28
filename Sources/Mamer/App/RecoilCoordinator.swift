import Foundation
import GunCalibrationLib

/// Owns the recoil feedback service: it connects to MAME's output network
/// server and arms the light guns whenever a game session starts. Built at
/// launch and rebuilt on a Preferences save through the one construction
/// path, so both always get the same wiring.
@MainActor
final class RecoilCoordinator {
    private let status: RecoilStatusDisplay
    /// Builds a service for one config; `playerForPID` gives the player who
    /// holds a gun.
    private let makeRecoilService: MakeService
    /// Told when a game session arms (true) or disarms (false) its guns.
    private let onSessionChanged: @MainActor (Bool) -> Void
    private var service: RecoilService?

    typealias MakeService = @MainActor (
        _ config: RecoilConfig, _ paths: AppPaths, _ playerForPID: @escaping (Int32) -> Int?
    ) -> RecoilService

    init(
        status: RecoilStatusDisplay,
        makeService: @escaping MakeService,
        onSessionChanged: @escaping @MainActor (Bool) -> Void
    ) {
        self.status = status
        makeRecoilService = makeService
        self.onSessionChanged = onSessionChanged
    }

    /// Launch step. A nil recoil config means disabled.
    func start(with config: AppConfig) {
        let recoil = AppConfigChanges.recoil(config)
        if recoil.enabled {
            service = makeService(config: recoil, paths: config.paths)
        } else {
            status.showRecoilStatus(String(localized: "Recoil: disabled"))
        }
    }

    /// A Preferences save: rebuilds the service when its config or the data
    /// paths changed.
    func configChanged(from previous: AppConfig, to next: AppConfig) {
        guard AppConfigChanges.recoilChanged(previous, next) else { return }
        service?.onStatus = nil
        service?.stop()
        service = nil
        start(with: next)
    }

    /// App termination.
    func stop() {
        service?.stop()
    }

    private func makeService(config recoilConfig: RecoilConfig, paths: AppPaths) -> RecoilService {
        // Player assignment follows the product identity (0x5750 ->
        // player 1, 0x5751 -> player 2), the same rule the dext uses to
        // fix slots. The DIP-derived key-set store must not move the
        // slot — it only picks which keyboard keys the gun types — or a
        // stale entry cross-wires the guns' recoil and LEDs.
        let service = makeRecoilService(recoilConfig, paths, { pid in GunModel.productPlayer(pid: pid) })
        RecoilServiceWiring.attach(
            to: service,
            onStatus: { [weak self] text in
                self?.status.showRecoilStatus(text)
            },
            // The idle LED display must yield the serial ports the moment a
            // game session arms its guns, and take them back afterwards.
            onSessionChanged: { [weak self] armed in
                self?.onSessionChanged(armed)
            }
        )
        service.start()
        return service
    }
}
