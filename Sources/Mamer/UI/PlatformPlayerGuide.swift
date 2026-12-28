import Foundation

/// The steps to playing a platform's games inside Mamer: download the core,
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

    struct Step: Equatable {
        let title: String
        let text: String
        var isDone = false
        var isBusy = false
        var buttons: [Button] = []
    }

    let steps: [Step]

    init(platform: String, core: PlatformCore, bios: PlatformBIOS?, isInUse: Bool) {
        let isReady = core.state == .installed && bios?.isReady != false
        steps = [Self.coreStep(core, platform: platform)]
            + (bios.map { [Self.biosStep($0, platform: platform)] } ?? [])
            + [Self.playerStep(platform: platform, isReady: isReady, isInUse: isInUse)]
    }

    private static func coreStep(_ core: PlatformCore, platform: String) -> Step {
        let title = "Download the core"
        switch core.state {
        case .missing:
            return Step(
                title: title,
                text: "The \(core.name) core runs \(platform) games. It is a free download from libretro.",
                buttons: [Button(title: "Download Core", action: .downloadCore)]
            )
        case .downloading:
            return Step(title: title, text: "Downloading the \(core.name) core…", isBusy: true)
        case .failed(let reason):
            return Step(
                title: title,
                text: "The \(core.name) core could not be downloaded: \(reason)",
                buttons: [Button(title: "Try Again", action: .downloadCore)]
            )
        case .installed:
            return Step(title: title, text: "The \(core.name) core is installed.", isDone: true)
        }
    }

    private static func biosStep(_ bios: PlatformBIOS, platform: String) -> Step {
        let title = "Add the BIOS"
        if bios.isSearching { return Step(title: title, text: "Looking for the BIOS…", isBusy: true) }
        let choose = Button(title: "Choose BIOS…", action: .chooseBIOS)
        let note = bios.note.map { "\n\($0)" } ?? ""
        let missing = bios.files.filter { !$0.isInstalled }
        guard bios.isReady else {
            return Step(
                title: title,
                text: "\(platform) games need the BIOS, the console's own software. It is copyrighted, so Mamer "
                    + "cannot download it: use a copy from your console. \(wanted(bios))\(note)",
                buttons: [choose, Button(title: "Search Again", action: .searchBIOS)]
            )
        }
        if bios.acceptsAnyVersion || missing.isEmpty {
            return Step(title: title, text: "The BIOS is installed.\(note)", isDone: true)
        }
        return Step(
            title: title,
            text: "Installed: \(list(bios.files.filter(\.isInstalled))). "
                + "Games from other regions need their own: \(list(missing)).\(note)",
            isDone: true,
            buttons: [choose]
        )
    }

    private static func wanted(_ bios: PlatformBIOS) -> String {
        if let hint = bios.hint { return hint }
        guard let bytes = bios.size else {
            return "You need \(list(bios.files)), a zip of several BIOS files. Leave it packed."
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
        return bios.acceptsAnyVersion
            ? "Any version works; the file is \(size)."
            : "One of these is enough to start, \(size) each: \(list(bios.files)). "
                + "Your file may have another name; Mamer checks its contents."
    }

    private static func playerStep(platform: String, isReady: Bool, isInUse: Bool) -> Step {
        let title = "Play in Mamer"
        if isInUse {
            let text = isReady
                ? "The built-in player runs \(platform) games."
                : "The built-in player is chosen. \(platform) games start once the steps above are done."
            return Step(title: title, text: text, isDone: isReady)
        }
        return Step(
            title: title,
            text: isReady
                ? "Everything is ready. Switch \(platform) to the built-in player."
                : "Finish the steps above first.",
            buttons: [Button(title: "Use Built-in Player", action: .usePlayer, isEnabled: isReady)]
        )
    }

    private static func list(_ files: [PlatformBIOS.File]) -> String {
        files.map { file in file.region.map { "\(file.name) (\($0))" } ?? file.name }.joined(separator: ", ")
    }
}
