import Foundation

/// The steps to playing a platform's games inside OmniEmu: download the core,
/// provide the BIOS, use the built-in player. AppKit-free, so the guidance
/// is unit tested without a window.
struct PlatformPlayerGuide: Equatable {
    enum Action: Equatable {
        case downloadCore
        case searchBIOS
        case chooseBIOS
        case usePlayer
    }

    struct Button: Equatable {
        let title: String
        let action: Action
        var isEnabled = true
    }

    /// A place to drag files to.
    struct Well: Equatable {
        let title: String
        /// Which files.
        let text: String
        /// Where to read how to get them.
        var link: AttributedString?
    }

    struct Step: Equatable {
        let title: String
        let text: String
        var isDone = false
        var isBusy = false
        /// Games start without it.
        var isOptional = false
        var buttons: [Button] = []
        /// Thanks whoever made what the step is about.
        var credit: AttributedString?
        var well: Well?
    }

    let steps: [Step]
    /// The core and the BIOS, as far as they are missing.
    var unfinishedSetup: [Step] { steps.dropLast().filter { !$0.isDone && !$0.isOptional } }

    init(platform: String, core: PlatformCore, bios: PlatformBIOS?, isInUse: Bool) {
        let isReady = core.state == .installed && (bios?.isReady != false || bios?.isOptional == true)
        steps = [Self.coreStep(core, platform: platform)]
            + (bios.map { [Self.biosStep($0, platform: platform)] } ?? [])
            + [Self.playerStep(platform: platform, isReady: isReady, isInUse: isInUse)]
    }

    private static func coreStep(_ core: PlatformCore, platform: String) -> Step {
        var step = coreProgress(core, platform: platform)
        step.credit = core.credit.thanks(for: core.name, from: core.source)
        return step
    }

    private static func coreProgress(_ core: PlatformCore, platform: String) -> Step {
        let title = String(localized: "Download the core")
        switch core.state {
        case .missing:
            return Step(
                title: title,
                text: String(localized: "The \(core.name) core runs \(platform) games. It is a free download from \(core.source?.name ?? Libretro.name)."),
                buttons: [Button(title: String(localized: "Download Core"), action: .downloadCore)]
            )
        case .bringYourOwn(let file, let folder):
            return Step(
                title: String(localized: "Add the core"),
                text: String(localized: "OmniEmu does not include or offer a core for \(platform) games. If you have built one yourself, put \(file), and the folder of libraries that belongs to it, in this folder:\n\(folder)")
            )
        case .downloading:
            return Step(title: title, text: String(localized: "Downloading the \(core.name) core…"), isBusy: true)
        case .failed(let reason):
            return Step(
                title: title,
                text: String(localized: "The \(core.name) core could not be downloaded: \(reason)"),
                buttons: [Button(title: String(localized: "Try Again"), action: .downloadCore)]
            )
        case .installed:
            return Step(title: title, text: String(localized: "The \(core.name) core is installed."), isDone: true)
        }
    }

    private static func biosStep(_ bios: PlatformBIOS, platform: String) -> Step {
        var step = bios.isKeyList ? keysStep(bios, platform: platform) : filesStep(bios, platform: platform)
        step.isOptional = bios.isOptional
        return step
    }

    private static func keysStep(_ bios: PlatformBIOS, platform: String) -> Step {
        let title = String(localized: "Add the keys")
        if bios.isSearching { return Step(title: title, text: String(localized: "Looking for the keys…"), isBusy: true) }
        let choose = Button(title: String(localized: "Choose File…"), action: .chooseBIOS)
        let note = bios.note.map { "\n\($0)" } ?? ""
        let well = Well(
            title: String(localized: "Drag your keys here"), text: bios.hint ?? "",
            link: bios.guide.map { .link(bios.guideTitle ?? String(localized: "How to get them from your console"), to: $0) }
        )
        return bios.isReady
            ? Step(title: title, text: String(localized: "The console's key is installed. You can add more keys at any time.") + note, isDone: true, buttons: [choose], well: well)
            : Step(
                title: title,
                text: String(localized: "\(platform) games are encrypted, and OmniEmu does not come with the keys. Please use the ones from a console you own.") + note,
                buttons: [choose, Button(title: String(localized: "Search Again"), action: .searchBIOS)], well: well
            )
    }

    private static func filesStep(_ bios: PlatformBIOS, platform: String) -> Step {
        let title = String(localized: "Add the BIOS")
        if bios.isSearching { return Step(title: title, text: String(localized: "Looking for the BIOS…"), isBusy: true) }
        let choose = Button(title: String(localized: "Choose BIOS…"), action: .chooseBIOS)
        let note = bios.note.map { "\n\($0)" } ?? ""
        let missing = bios.files.filter { !$0.isInstalled }
        guard bios.isReady else {
            return Step(
                title: title,
                text: need(bios, platform: platform) + progress(bios) + note,
                buttons: [choose, Button(title: String(localized: "Search Again"), action: .searchBIOS)],
                well: well(bios)
            )
        }
        if bios.acceptsAnyVersion || missing.isEmpty {
            return Step(title: title, text: String(localized: "The BIOS is installed.\(note)"), isDone: true)
        }
        return Step(
            title: title,
            text: String(localized: "Installed: \(list(bios.files.filter(\.isInstalled))). Games from other regions need their own: \(list(missing)).\(note)"),
            isDone: true,
            buttons: [choose]
        )
    }

    /// Where several files are needed, which are there.
    private static func progress(_ bios: PlatformBIOS) -> String {
        let installed = bios.files.filter(\.isInstalled)
        guard !installed.isEmpty else { return "" }
        return "\n" + String(localized: "Installed: \(list(installed)). Still missing: \(list(bios.files.filter { !$0.isInstalled })).")
    }

    /// Why the BIOS is wanted, and the right way to get it.
    private static func need(_ bios: PlatformBIOS, platform: String) -> String {
        bios.isFreeFromMaker
            ? String(localized: "\(platform) games need the BIOS, the console's own software. Its maker offers it as a free download. Get it there: copies on other sites may be altered.")
            : String(localized: "\(platform) games need the BIOS, the console's own software. It is copyrighted, so OmniEmu cannot download it. You may find copies online, but sharing them is usually not allowed, and they may be altered or the wrong version. Please do it the right way and copy it from a console you own.")
    }

    private static func well(_ bios: PlatformBIOS) -> Well {
        Well(
            title: String(localized: "Drag your BIOS files here"),
            text: wanted(bios),
            link: bios.guide.map { .link(String(localized: "How to get your BIOS files"), to: $0) }
        )
    }

    private static func wanted(_ bios: PlatformBIOS) -> String {
        if let hint = bios.hint { return hint }
        guard let bytes = bios.size else {
            return String(localized: "You need \(list(bios.files)), a zip of several BIOS files. Leave it packed.")
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
        return bios.acceptsAnyVersion
            ? String(localized: "Any version works, such as \(list(bios.files)); the file is \(size). OmniEmu checks its contents, so any name will do.")
            : String(localized: "One of these is enough to start, \(size) each: \(list(bios.files)). Your file may have another name; OmniEmu checks its contents.")
    }

    private static func playerStep(platform: String, isReady: Bool, isInUse: Bool) -> Step {
        let title = String(localized: "Play in OmniEmu")
        if isInUse {
            let text = isReady
                ? String(localized: "The built-in player runs \(platform) games.")
                : String(localized: "The built-in player is chosen. \(platform) games start once the steps above are done.")
            return Step(title: title, text: text, isDone: isReady)
        }
        return Step(
            title: title,
            text: isReady
                ? String(localized: "Everything is ready. Switch \(platform) to the built-in player.")
                : String(localized: "Finish the steps above first."),
            buttons: [Button(title: String(localized: "Use Built-in Player"), action: .usePlayer, isEnabled: isReady)]
        )
    }

    private static func list(_ files: [PlatformBIOS.File]) -> String {
        files.map { file in file.region.map { "\(file.name) (\($0))" } ?? file.name }.joined(separator: ", ")
    }
}
