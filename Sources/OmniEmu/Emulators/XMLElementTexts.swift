import Foundation

/// The text of every element of a small XML file, for files of which only a
/// few values matter.
struct XMLElementTexts {
    private let elements: [(path: [String], text: String)]

    /// What was read before any damage counts.
    init(_ data: Data) {
        let collector = Collector(), parser = XMLParser(data: data)
        parser.delegate = collector
        parser.parse()
        elements = collector.elements
    }

    /// In the order of the file.
    /// - Parameter path: the element's names, without the root's.
    func texts(at path: String...) -> [String] {
        elements.filter { $0.path.dropFirst().elementsEqual(path) }.map(\.text)
    }

    /// Texts right below the root whose element's name starts with `prefix`.
    func texts(startingWith prefix: String) -> [String] {
        elements.filter { $0.path.count == 2 && $0.path[1].hasPrefix(prefix) }.map(\.text)
    }

    private final class Collector: NSObject, XMLParserDelegate {
        private(set) var elements: [(path: [String], text: String)] = []
        private var open: [(name: String, text: String)] = []

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String]
        ) {
            open.append((name, ""))
        }

        func parser(_ parser: XMLParser, foundCharacters text: String) {
            guard !open.isEmpty else { return }
            open[open.count - 1].text += text
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard let last = open.last else { return }
            elements.append((open.map(\.name), last.text.trimmingCharacters(in: .whitespacesAndNewlines)))
            open.removeLast()
        }
    }
}
