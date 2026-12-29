import AppKit

/// The "Add Platform" dialog: a console from the catalog, or a MAME
/// software list the catalog does not know.
@MainActor
final class AddPlatformSheet: NSObject {
    struct Choice: Equatable {
        /// The console key or software list.
        let name: String
        /// Whether to download the built-in player's core and play in it;
        /// nil when there is none to offer.
        let wantsCore: Bool?
    }

    let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 34, width: 300, height: 26), pullsDown: false)
    let listField = NSTextField(frame: NSRect(x: 0, y: 4, width: 300, height: 24))
    /// Where the list's name goes otherwise: only catalog consoles have cores.
    let coreCheckbox = NSButton(frame: NSRect(x: 0, y: 6, width: 300, height: 20))
    let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 64))

    private let coreName: (_ consoleKey: String) -> String?

    /// - Parameter coreName: the built-in player's core for a console; nil
    ///   for one it cannot run.
    init(consoles: [ConsoleCatalog.Console], coreName: @escaping (_ consoleKey: String) -> String?) {
        self.coreName = coreName
        super.init()
        for console in consoles {
            popUp.addItem(withTitle: console.title)
            popUp.lastItem?.representedObject = console.key
        }
        popUp.menu?.addItem(.separator())
        popUp.addItem(withTitle: String(localized: "Other MAME software list…"))
        popUp.target = self
        popUp.action = #selector(consoleChanged(_:))
        listField.placeholderString = String(localized: "Software list machine, such as c64")
        coreCheckbox.setButtonType(.switch)
        coreCheckbox.title = String(localized: "Download built-in core")
        coreCheckbox.state = .on
        [popUp, listField, coreCheckbox].forEach(accessory.addSubview)
        consoleChanged(popUp)
    }

    private var consoleKey: String? { popUp.selectedItem?.representedObject as? String }

    var choice: Choice {
        Choice(
            name: consoleKey ?? listField.stringValue,
            wantsCore: consoleKey.flatMap(coreName).map { _ in coreCheckbox.state == .on }
        )
    }

    /// Nil when cancelled.
    func runModal() -> Choice? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Add Platform")
        alert.informativeText = String(localized: "Then add its game folders and choose the emulator that runs them.")
        alert.accessoryView = accessory
        alert.addButton(withTitle: String(localized: "Add"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn ? choice : nil
    }

    @objc private func consoleChanged(_ sender: NSPopUpButton) {
        listField.isHidden = consoleKey != nil
        let core = consoleKey.flatMap(coreName)
        coreCheckbox.isHidden = core == nil
        coreCheckbox.toolTip = core.map {
            String(localized: "Downloads \($0) and plays this platform's games inside OmniEmu.")
        }
    }
}
