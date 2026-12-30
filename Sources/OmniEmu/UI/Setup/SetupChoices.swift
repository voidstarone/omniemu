import Foundation

/// One line of the setup assistant's list.
struct SetupChoiceRow: Equatable {
    enum ID: Hashable {
        case emulator(String)
        case core(String)
    }

    let id: ID
    let name: String
    /// The consoles it runs.
    let systems: String
    /// Who made it, for what OmniEmu itself downloads and runs.
    var credit: String?
    let status: String
    let isSelected: Bool
    /// False while there is nothing to choose, and once a download started:
    /// it is neither cancelled nor removed.
    let canToggle: Bool
    /// The user can point at a copy OmniEmu did not find.
    let canLocate: Bool
    let toolTip: String?
}

struct SetupChoiceGroup: Equatable {
    let title: String
    let rows: [SetupChoiceRow]
}

/// What the user can choose from during setup: the emulators on this Mac,
/// those OmniEmu can download, and the built-in player's cores. AppKit-free,
/// so the rules are tested without a window.
@MainActor
final class SetupChoices {
    /// Runs whenever `groups` may have changed.
    var onChange: (@MainActor () -> Void)?

    private let detect: @MainActor () -> [EmulatorConfig]
    private let installers: EmulatorInstallerCatalog
    private let cores: LibretroCoreStore
    private let backends: [EmulatorBackend]
    private let offers: [SetupCoreOffer]
    private let consoleNames: ConsoleNames
    /// What `detect` last found, by emulator id.
    private var detected: [String: EmulatorConfig] = [:]
    /// Executables the user pointed at, overriding detection.
    private var located: [String: EmulatorConfig] = [:]
    /// The user's own ticks; everything else is as it starts.
    private var ticks: [SetupChoiceRow.ID: Bool] = [:]

    init(
        detect: @escaping @MainActor () -> [EmulatorConfig],
        installers: EmulatorInstallerCatalog,
        cores: LibretroCoreStore,
        backends: [EmulatorBackend] = EmulatorBackend.all,
        offers: [SetupCoreOffer] = SetupCoreOffer.offers(),
        consoleNames: ConsoleNames = .standard
    ) {
        self.detect = detect
        self.installers = installers
        self.cores = cores
        self.backends = backends
        self.offers = offers
        self.consoleNames = consoleNames
        refresh()
        installers.all.forEach { $0.addObserver { [weak self] in self?.refresh() } }
        cores.addObserver { [weak self] in self?.onChange?() }
    }

    // MARK: - The list

    var groups: [SetupChoiceGroup] {
        let emulators = backends.filter { $0.detection != nil }
        return [
            SetupChoiceGroup(title: String(localized: "Emulators"), rows: emulators.filter { isUsable($0) }.map(row(for:))),
            SetupChoiceGroup(title: String(localized: "Built-In Player"), rows: hasPlayer ? offers.map(row(for:)) : []),
            // Last, as there is nothing to choose.
            SetupChoiceGroup(title: String(localized: "Not on This Mac"), rows: emulators.filter { !isUsable($0) }.map(row(for:))),
        ].filter { !$0.rows.isEmpty }
    }

    private var hasPlayer: Bool { config(of: BackendID.libretro) != nil }

    private func config(of id: String) -> EmulatorConfig? { located[id] ?? detected[id] }

    private func isUsable(_ backend: EmulatorBackend) -> Bool {
        config(of: backend.id) != nil || installers.installer(for: backend.id) != nil
    }

    private func row(for backend: EmulatorBackend) -> SetupChoiceRow {
        let id = SetupChoiceRow.ID.emulator(backend.id)
        let config = config(of: backend.id)
        let installer = config == nil ? installers.installer(for: backend.id) : nil
        let isInstalling = installer?.isInstalling ?? false
        return SetupChoiceRow(
            id: id,
            name: backend.displayName,
            systems: systems(of: backend),
            status: config != nil ? String(localized: "Installed") : installer?.setupStatus ?? String(localized: "Not installed"),
            isSelected: isUsable(backend) && (isInstalling || isTicked(backend)),
            canToggle: isUsable(backend) && !isInstalling,
            canLocate: config == nil && !isInstalling && backend.detection?.installation != nil,
            toolTip: config?.executable
                ?? installer.map { EmulatorInstallOffer($0, executableInUse: nil).text }
                ?? backend.detection?.missingStatus
        )
    }

    private func row(for offer: SetupCoreOffer) -> SetupChoiceRow {
        let failure = cores.failure(of: offer.core)
        let isInstalling = cores.isInstalling(offer.core)
        let status = if cores.installedCore(offer.core) != nil { String(localized: "Installed") }
            else if isInstalling { String(localized: "Downloading…") }
            else if failure == nil, isTicked(offer), !isFetchedNow(offer) { String(localized: "When needed") }
            else { failure == nil ? String(localized: "Download") : String(localized: "Failed") }
        return SetupChoiceRow(
            id: .core(offer.core.name),
            name: offer.core.displayName,
            systems: titles(offer.consoles),
            credit: String(localized: "By \(offer.core.credit.makers)"),
            status: status,
            isSelected: isTicked(offer),
            canToggle: !isInstalling,
            canLocate: false,
            toolTip: failure ?? toolTip(for: offer)
        )
    }

    private func toolTip(for offer: SetupCoreOffer) -> String {
        let thanks = String(offer.core.credit.thanks(for: offer.core.displayName, from: offer.core.source).characters)
        guard offer.needsFirmware else { return thanks }
        return String(localized: "Some of its games need the console's BIOS files, which you can add in Preferences → Platforms.") + "\n\n" + thanks
    }

    private func isTicked(_ offer: SetupCoreOffer) -> Bool {
        cores.isInstalling(offer.core) || ticks[.core(offer.core.name)] ?? true
    }

    /// Whether setup fetches the core, not the library once it has games.
    private func isFetchedNow(_ offer: SetupCoreOffer) -> Bool {
        isTicked(offer) && (!offer.isOnDemand || ticks[.core(offer.core.name)] == true)
    }

    /// An emulator that is here is used. One to download is not needed where
    /// something here runs its consoles before it would.
    private func isTicked(_ backend: EmulatorBackend) -> Bool {
        ticks[.emulator(backend.id)] ?? (config(of: backend.id) != nil || !backends.contains { other in
            other.precedence < backend.precedence && config(of: other.id) != nil
                && backend.consoles.allSatisfy { other.runsByDefault($0.key) }
        })
    }

    private func systems(of backend: EmulatorBackend) -> String {
        backend.consoles.isEmpty && !backend.unlistedConsoles.isEmpty
            ? String(localized: "Many systems") : titles(backend.consoles)
    }

    private func titles(_ consoles: [ConsoleCatalog.Console]) -> String {
        consoles.map(consoleNames.name(of:)).joined(separator: ", ")
    }

    // MARK: - Choosing

    /// Looks for emulators again: one may just have been installed.
    func refresh() {
        detected = Dictionary(detect().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        onChange?()
    }

    func select(_ id: SetupChoiceRow.ID, _ isSelected: Bool) {
        ticks[id] = isSelected
        onChange?()
    }

    /// Uses the copy of an emulator the user pointed at.
    func locate(_ emulatorID: String, executable: String) {
        guard let backend = backends.first(where: { $0.id == emulatorID }),
              let config = EmulatorDetector.config(for: backend, executable: executable) else { return }
        located[emulatorID] = config
        select(.emulator(emulatorID), true)
    }

    // MARK: - Downloads

    /// Starts what is ticked and not here yet. It goes on in the background,
    /// also after setup.
    func startDownloads() {
        for backend in backends where config(of: backend.id) == nil && isTicked(backend) {
            installers.installer(for: backend.id)?.install()
        }
        guard hasPlayer else { return }
        offers.filter(isFetchedNow).forEach { cores.install($0.core) }
    }

    /// Names of what is on its way.
    var downloading: [String] {
        installers.all.filter(\.isInstalling).map(\.release.name)
            + offers.filter { cores.isInstalling($0.core) }.map(\.core.displayName)
    }

    /// Names of what could not be downloaded.
    var failed: [String] {
        installers.all.filter { config(of: $0.backendID) == nil && $0.hasFailed }.map(\.release.name)
            + offers.filter { cores.failure(of: $0.core) != nil }.map(\.core.displayName)
    }

    // MARK: - Result

    func apply(to base: AppConfig, lightGunsEnabled: Bool) -> AppConfig {
        let tickedCores = offers.filter(isTicked)
        var unchecked = Set(backends.map(\.id).filter { ticks[.emulator($0)] == false })
        // Without a core there is nothing the player could run.
        if tickedCores.isEmpty { unchecked.insert(BackendID.libretro) }
        let choices = SetupSelection.choices(
            detected: backends.map { (id: $0.id, config: config(of: $0.id)) }, unchecked: unchecked
        )
        var updated = SetupSelection.apply(
            base: base, selected: choices.selected, disabledIDs: choices.disabledIDs, lightGunsEnabled: lightGunsEnabled
        )
        SetupSelection.choosePlayer(
            wanted: offers.filter { ticks[.core($0.core.name)] == true },
            unwanted: offers.filter { !isTicked($0) },
            in: &updated
        )
        return updated
    }
}

private extension EmulatorInstaller {
    var isInstalling: Bool {
        if case .installing = state { return true }
        return false
    }

    var hasFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    var setupStatus: String {
        switch state {
        case .missing, .installed: String(localized: "Download")
        case .installing: String(localized: "Downloading…")
        case .failed: String(localized: "Failed")
        }
    }
}
