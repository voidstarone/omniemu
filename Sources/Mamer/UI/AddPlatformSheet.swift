import AppKit

/// The "Add Platform" dialog: a console from the catalog, or a MAME
/// software list the catalog does not know.
@MainActor
final class AddPlatformSheet: NSObject {
    private let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 34, width: 300, height: 26), pullsDown: false)
    private let listField = NSTextField(frame: NSRect(x: 0, y: 4, width: 300, height: 24))

    /// Returns the console key or software list, nil when cancelled.
    func runModal(consoles: [ConsoleCatalog.Console]) -> String? {
        for console in consoles {
            popUp.addItem(withTitle: console.title)
            popUp.lastItem?.representedObject = console.key
        }
        popUp.menu?.addItem(.separator())
        popUp.addItem(withTitle: String(localized: "Other MAME software list…"))
        popUp.target = self
        popUp.action = #selector(consoleChanged(_:))
        listField.placeholderString = String(localized: "Software list machine, such as c64")
        consoleChanged(popUp)

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 64))
        accessory.addSubview(popUp)
        accessory.addSubview(listField)
        let alert = NSAlert()
        alert.messageText = String(localized: "Add Platform")
        alert.informativeText = String(localized: "Then add its game folders and choose the emulator that runs them.")
        alert.accessoryView = accessory
        alert.addButton(withTitle: String(localized: "Add"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return popUp.selectedItem?.representedObject as? String ?? listField.stringValue
    }

    @objc private func consoleChanged(_ sender: NSPopUpButton) {
        listField.isHidden = sender.selectedItem?.representedObject != nil
    }
}
