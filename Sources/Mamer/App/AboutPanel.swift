import AppKit

/// Shows the About panel.
@MainActor
protocol AboutPanelPresenting: AnyObject {
    func show(_ credits: AboutCredits)
}

/// The standard panel, which scrolls the credits and follows their links.
@MainActor
final class AboutPanelPresenterImpl: AboutPanelPresenting {
    private let app: NSApplication

    init(app: NSApplication) {
        self.app = app
    }

    func show(_ credits: AboutCredits) {
        app.orderFrontStandardAboutPanel(options: [.credits: Self.text(of: credits)])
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
                add(AttributedString(entry.license), small, .secondaryLabelColor)
            }
        }
        return text
    }
}
