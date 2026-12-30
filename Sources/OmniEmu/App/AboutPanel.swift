import AppKit

/// Shows the About panel.
@MainActor
protocol AboutPanelPresenting: AnyObject {
    func show(_ credits: AboutCredits)
}

/// What the About window says of the app itself.
struct AppIdentity {
    let name: String
    let version: String
    let icon: NSImage?

    init(infoDictionary: [String: Any], icon: NSImage?) {
        func text(_ key: String) -> String { infoDictionary[key] as? String ?? "" }
        name = text("CFBundleName")
        version = "\(text("CFBundleShortVersionString")) (\(text("CFBundleVersion")))"
        self.icon = icon
    }
}

/// Like the standard panel, with a line below the credits that stays put
/// while they scroll.
@MainActor
final class AboutPanelPresenterImpl: AboutPanelPresenting {
    private let identity: AppIdentity
    private let links: LinkOpening
    private var window: NSWindow?

    init(identity: AppIdentity, links: LinkOpening) {
        self.identity = identity
        self.links = links
    }

    func show(_ credits: AboutCredits) {
        let window = window ?? makeWindow()
        self.window = window
        window.contentView = content(for: credits)
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 460), styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        window.title = String(localized: "About OmniEmu")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        return window
    }

    func content(for credits: AboutCredits) -> NSView {
        let icon = NSImageView()
        icon.image = identity.icon
        let name = NSTextField(labelWithString: identity.name)
        name.font = .boldSystemFont(ofSize: 16)
        let version = NSTextField(labelWithString: identity.version)
        version.font = .systemFont(ofSize: 11)
        version.textColor = .secondaryLabelColor
        version.isSelectable = true

        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.drawsBackground = false
            text.textStorage?.setAttributedString(Self.text(of: credits))
        }

        let stack = NSStackView(views: [icon, name, version, scroll, LinkButton.donation(links: links)])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(12, after: version)
        stack.setCustomSpacing(12, after: scroll)
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 16, bottom: 14, right: 16)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 72),
            icon.heightAnchor.constraint(equalToConstant: 72),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            stack.widthAnchor.constraint(equalToConstant: 340),
            stack.heightAnchor.constraint(equalToConstant: 460),
        ])
        return stack
    }

    static func text(of credits: AboutCredits) -> NSAttributedString {
        let text = NSMutableAttributedString()
        func add(_ line: AttributedString, _ font: NSFont, _ color: NSColor, spaceBefore: CGFloat = 0) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.paragraphSpacingBefore = spaceBefore
            let start = text.length
            if start > 0 { text.append(NSAttributedString(string: "\n")) }
            text.append(NSAttributedString(line))
            text.addAttributes(
                [.font: font, .foregroundColor: color, .paragraphStyle: paragraph],
                range: NSRange(location: start, length: text.length - start)
            )
        }
        let small = NSFont.systemFont(ofSize: 10)
        for section in credits.sections {
            add(section.thanks, .systemFont(ofSize: 11), .labelColor, spaceBefore: text.length > 0 ? 24 : 0)
            for entry in section.entries {
                add(entry.name, .boldSystemFont(ofSize: 11), .labelColor, spaceBefore: 10)
                add(AttributedString(entry.makers), .systemFont(ofSize: 11), .labelColor)
                add(AttributedString(entry.purpose), small, .secondaryLabelColor)
                add(entry.license, small, .secondaryLabelColor)
            }
        }
        return text
    }
}
