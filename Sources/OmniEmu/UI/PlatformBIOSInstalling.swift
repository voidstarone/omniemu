import Foundation

/// A platform's BIOS files, as the Platforms tab guides through them.
struct PlatformBIOS: Equatable {
    struct File: Equatable {
        /// As the core names it; the user's copy may be called anything.
        let name: String
        let region: String?
        let isInstalled: Bool
    }

    /// The versions the core knows, one per region.
    let files: [File]
    /// Any other version does as well.
    let acceptsAnyVersion: Bool
    /// Nil for an archive, which stays packed.
    let size: Int?
    /// Games can start.
    let isReady: Bool
    let isSearching: Bool
    /// How the last search or choice of a file went.
    let note: String?
    /// What to provide, where the files' names would not tell.
    var hint: String?
    /// Address of a page on how to get the files.
    var guide: String?
    /// What that page is about, where it is not the console.
    var guideTitle: String?
    /// The console's maker lets everyone download the files.
    var isFreeFromMaker = false
    /// Most games start without it.
    var isOptional = false
    /// Keys, of which there can always be more.
    var isKeyList = false
}

/// Finds and takes in the BIOS files the built-in player needs.
@MainActor
protocol PlatformBIOSInstalling: AnyObject {
    /// Nil when the platform needs none.
    func bios(for consoleKey: String) -> PlatformBIOS?
    /// Looks near the games and where other emulators keep theirs.
    func search(consoleKey: String, gameFolders: [String])
    /// Searches unless this platform was searched before.
    func searchOnce(consoleKey: String, gameFolders: [String])
    /// Copies the BIOS files among `picked`, which may include folders.
    func add(_ picked: [URL], consoleKey: String)
    /// Runs `handler` whenever a search starts or ends.
    func observeBIOS(_ handler: @escaping @MainActor () -> Void)
}

/// Tells about a platform's BIOS without holding up the main actor.
@MainActor
protocol PlatformBIOSLoading: PlatformBIOSInstalling {
    /// Nil when the platform needs none.
    func loadBIOS(for consoleKey: String) async -> PlatformBIOS?
}

@MainActor
final class PlatformBIOSInstallerImpl: PlatformBIOSLoading {
    private let firmware: LibretroFirmwareStore
    private var searching: Set<String> = []
    private var searched: Set<String> = []
    private var notes: [String: String] = [:]
    private var observers: [@MainActor () -> Void] = []

    init(firmware: LibretroFirmwareStore) {
        self.firmware = firmware
    }

    private func system(_ consoleKey: String) -> LibretroSystem? {
        LibretroSystem.system(forConsoleKey: consoleKey).flatMap { $0.firmware.isEmpty ? nil : $0 }
    }

    func bios(for consoleKey: String) -> PlatformBIOS? {
        system(consoleKey).map { describe($0, installed: firmware.installed(for: $0), isReady: firmware.isReady($0)) }
    }

    func loadBIOS(for consoleKey: String) async -> PlatformBIOS? {
        guard let system = system(consoleKey) else { return nil }
        let (installed, isReady) = await BackgroundDiskWork.value { [firmware] in
            (firmware.installed(for: system), firmware.isReady(system))
        }
        return describe(system, installed: installed, isReady: isReady)
    }

    private func describe(_ system: LibretroSystem, installed: [LibretroFirmware], isReady: Bool) -> PlatformBIOS {
        let consoleKey = system.console.key
        let installed = Set(installed.map(\.fileName))
        var names = Set<String>()
        // Several versions can go by one file name.
        let files = system.firmware.filter { !$0.isFallback && names.insert($0.fileName).inserted }
        return PlatformBIOS(
            files: files.map {
                PlatformBIOS.File(
                    name: ($0.fileName as NSString).lastPathComponent,
                    region: $0.region,
                    isInstalled: installed.contains($0.fileName)
                )
            },
            acceptsAnyVersion: system.firmware.contains(where: \.isFallback),
            size: system.firmware[0].size,
            isReady: isReady,
            isSearching: searching.contains(consoleKey),
            note: notes[consoleKey],
            hint: system.firmwareHint,
            guide: system.firmwareGuide,
            guideTitle: system.firmwareGuideTitle,
            isFreeFromMaker: system.isFirmwareFreeFromMaker,
            isOptional: system.firmwareOnlyTypes != nil,
            isKeyList: system.firmware.contains(where: \.isKeyList)
        )
    }

    func searchOnce(consoleKey: String, gameFolders: [String]) {
        guard !searched.contains(consoleKey) else { return }
        search(consoleKey: consoleKey, gameFolders: gameFolders)
    }

    func search(consoleKey: String, gameFolders: [String]) {
        searched.insert(consoleKey)
        let folders = gameFolders.map {
            URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true)
        }
        run(consoleKey, { firmware, system in
            firmware.collect(for: system, near: folders)
            return !firmware.installed(for: system).isEmpty ? nil : String(localized: "OmniEmu found none near your games or in other emulators' folders.")
        })
    }

    func add(_ picked: [URL], consoleKey: String) {
        guard !picked.isEmpty else { return }
        run(consoleKey, { firmware, system in
            guard !firmware.add(picked, for: system) else {
                guard !firmware.isReady(system) else { return nil }
                let missing = BIOSNeed(system: system, region: nil, installed: firmware.installed(for: system)).examples
                return String(localized: "Added. Still missing: \(missing.formatted(.list(type: .and))).")
            }
            if !system.firmware.contains(where: \.isArchive), picked.contains(where: { ["zip", "7z", "rar"].contains($0.pathExtension.lowercased()) }) {
                return String(localized: "Unpack the archive first, then choose the file inside it.")
            }
            if system.firmware.contains(where: \.isKeyList) {
                return String(localized: "The console's key is not in that file.")
            }
            return String(localized: "The core cannot use that BIOS. The copy may be damaged or a different version.")
        })
    }

    /// Works off the main actor: the folders may be on a network drive.
    private func run(
        _ consoleKey: String,
        _ work: @escaping @Sendable (LibretroFirmwareStore, LibretroSystem) -> String?
    ) {
        guard let system = system(consoleKey), searching.insert(consoleKey).inserted else { return }
        notes[consoleKey] = nil
        notifyObservers()
        let firmware = firmware
        BackgroundDiskWork.run({ work(firmware, system) }, then: { [weak self] note in
            self?.searching.remove(consoleKey)
            self?.notes[consoleKey] = note
            self?.notifyObservers()
        })
    }

    func observeBIOS(_ handler: @escaping @MainActor () -> Void) { observers.append(handler) }

    private func notifyObservers() { observers.forEach { $0() } }
}
