import Foundation

/// Parses MAME's XML dumps (`-listxml`, `-listsoftware`) into the metadata
/// subset OmniEmu keeps. Pure: input is a stream, output is values, so the
/// parsing rules are testable without spawning MAME.
enum MAMEListXMLParser {
    /// Machines from a `mame -listxml` dump, name-sorted; devices are
    /// skipped. Nil when the document is malformed or truncated — a partial
    /// result must never be mistaken for the full list.
    static func parseMachines(from stream: InputStream) -> [MachineMetadata]? {
        let delegate = MachinesParserDelegate()
        guard parse(stream, delegate: delegate, label: "machine") else { return nil }
        return delegate.results.values.sorted { $0.name < $1.name }
    }

    /// Entries from a `mame <machine> -listsoftware` dump, name-sorted. Nil
    /// when the document is malformed or truncated.
    static func parseSoftware(from stream: InputStream) -> [SoftwareMetadata]? {
        let delegate = SoftwareParserDelegate()
        guard parse(stream, delegate: delegate, label: "software") else { return nil }
        return delegate.results.values.sorted { $0.name < $1.name }
    }

    static func parseMachines(from data: Data) -> [MachineMetadata]? {
        parseMachines(from: InputStream(data: data))
    }

    static func parseSoftware(from data: Data) -> [SoftwareMetadata]? {
        parseSoftware(from: InputStream(data: data))
    }

    /// listxml is ~320 MB for modern MAME, so documents are streamed
    /// instead of loaded into memory.
    private static func parse(_ stream: InputStream, delegate: XMLParserDelegate, label: String) -> Bool {
        let xml = XMLParser(stream: stream)
        xml.delegate = delegate
        guard xml.parse() else {
            NSLog("MAMEListXMLParser: %@ XML parse failed: %@", label, xml.parserError?.localizedDescription ?? "unknown error")
            return false
        }
        return true
    }
}

// MARK: - Parser delegates

private final class MachinesParserDelegate: NSObject, XMLParserDelegate {
    var results: [String: MachineMetadata] = [:]
    private var currentName: String?
    private var currentDescription: String?
    private var currentYear: String?
    private var currentManufacturer: String?
    private var currentSourceFile: String?
    private var currentCloneOf: String?
    private var currentCategory: String?
    private var currentRunnable: Bool = true
    private var isDevice: Bool = false
    private var inMachine: Bool = false
    private var currentControls: Set<String> = []
    private var currentButtons = 0
    private var currentPlayers: Int?
    private var currentCoins: Int?
    private var isBios: Bool = false
    private var textBuffer: String = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        textBuffer = ""
        if elementName == "machine", let name = attributeDict["name"] {
            inMachine = true
            currentName = name
            currentDescription = nil
            currentYear = nil
            currentManufacturer = nil
            currentSourceFile = attributeDict["sourcefile"]
            currentCloneOf = attributeDict["cloneof"]
            currentCategory = attributeDict["category"]
            currentRunnable = attributeDict["runnable"] != "no"
            isDevice = attributeDict["isdevice"] == "yes"
            currentControls = []
            currentButtons = 0
            currentPlayers = nil
            currentCoins = nil
            isBios = attributeDict["isbios"] == "yes"
        } else if elementName == "input", inMachine {
            // "0" marks machines nobody plays (jukeboxes, computers).
            currentPlayers = attributeDict["players"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            // MAME leaves the count out when there are none.
            currentCoins = attributeDict["coins"].flatMap(Int.init) ?? 0
            if let buttons = attributeDict["buttons"], let count = Int(buttons), count > currentButtons {
                currentButtons = count
            }
        } else if elementName == "control", inMachine {
            // type may be a comma-separated list, e.g. "stick,lightgun".
            // MAME >= 0.280 spells 8-way joysticks type="joy" ways="8"
            // (and moved the button count onto this element), so fold the
            // ways attribute back into the control type.
            let types = (attributeDict["type"] ?? "").split(separator: ",")
            let ways = attributeDict["ways"]
            for type in types {
                let trimmed = type.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    currentControls.insert(Self.normalizedControlType(trimmed, ways: ways))
                }
            }
            if let buttons = attributeDict["buttons"], let count = Int(buttons), count > currentButtons {
                currentButtons = count
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inMachine {
            textBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inMachine else { return }
        let text = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "description": currentDescription = text
        case "year": currentYear = text
        case "manufacturer": currentManufacturer = text
        case "machine":
            if !isDevice, let name = currentName {
                results[name] = MachineMetadata(
                    name: name,
                    description: currentDescription ?? name,
                    year: currentYear,
                    manufacturer: currentManufacturer,
                    sourceFile: currentSourceFile,
                    runnable: currentRunnable,
                    lightgun: currentControls.contains("lightgun"),
                    isBios: isBios,
                    cloneOf: currentCloneOf,
                    category: currentCategory,
                    controls: currentControls.sorted(),
                    buttons: currentButtons,
                    players: currentPlayers,
                    coins: currentCoins
                )
            }
            inMachine = false
            currentName = nil
        default: break
        }
    }

    /// Folds MAME's type/ways split back into a single control type:
    /// type="joy" ways="8" -> "joy8way". Non-joystick types pass through
    /// untouched ("lightgun", "dial", "only_buttons", ...).
    private static func normalizedControlType(_ type: String, ways: String?) -> String {
        guard let ways, ways.count == 1 else { return type }
        switch type {
        case "joy", "stick": return "joy\(ways)way"
        case "doublejoy": return "doublejoy\(ways)way"
        default: return type
        }
    }
}

private final class SoftwareParserDelegate: NSObject, XMLParserDelegate {
    var results: [String: SoftwareMetadata] = [:]
    private var currentName: String?
    private var currentDescription: String?
    private var currentYear: String?
    private var currentPublisher: String?
    private var currentCloneOf: String?
    private var inSoftware: Bool = false
    private var textBuffer: String = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        textBuffer = ""
        if elementName == "software", let name = attributeDict["name"] {
            inSoftware = true
            currentName = name
            currentDescription = nil
            currentYear = nil
            currentPublisher = nil
            currentCloneOf = attributeDict["cloneof"]
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSoftware {
            textBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inSoftware else { return }
        let text = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "description": currentDescription = text
        case "year": currentYear = text
        case "publisher": currentPublisher = text
        case "software":
            if let name = currentName {
                results[name] = SoftwareMetadata(
                    name: name,
                    description: currentDescription ?? name,
                    year: currentYear,
                    publisher: currentPublisher,
                    cloneOf: currentCloneOf
                )
            }
            inSoftware = false
            currentName = nil
        default: break
        }
    }
}
