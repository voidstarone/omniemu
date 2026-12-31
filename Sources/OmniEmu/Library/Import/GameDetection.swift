import Foundation

/// What a file turned out to be a game for.
struct DetectedGame: Equatable, Sendable {
    /// Console keys, the likeliest first.
    var consoles: [String]
    /// The file itself says so. Otherwise the user is asked, even about a
    /// single console.
    var isCertain: Bool
    var region: GameRegion?
    /// The file type players know the game by, where the file may go by
    /// another; without the dot.
    var fileType: String?

    static func certain(_ console: String, region: GameRegion? = nil, fileType: String? = nil) -> DetectedGame {
        DetectedGame(consoles: [console], isCertain: true, region: region, fileType: fileType)
    }

    static func possible(_ consoles: [String]) -> DetectedGame {
        DetectedGame(consoles: consoles, isCertain: false)
    }
}

/// Tells which console a file is a game for. Blocks on disk I/O.
protocol GameDetecting: Sendable {
    /// Nil when the file does not tell.
    func detect(_ file: URL) -> DetectedGame?
}

/// Asks one after the other; the first that knows for certain wins, else
/// the first with a suspicion.
struct GameDetectorChainImpl: GameDetecting {
    let detectors: [GameDetecting]

    func detect(_ file: URL) -> DetectedGame? {
        var suspicion: DetectedGame?
        for detector in detectors {
            guard let found = detector.detect(file) else { continue }
            if found.isCertain { return found }
            suspicion = suspicion ?? found
        }
        return suspicion
    }

    /// Contents first, then names.
    static func standard(readers: GameFileReaders, files: HostFileSystem, arcadeSets: ArcadeSetNaming) -> GameDetectorChainImpl {
        let identifier = LibretroGameIdentifierImpl(
            zipReader: readers.zips, discReader: readers.nintendoDiscs, files: files
        )
        return GameDetectorChainImpl(detectors: [
            CartridgeDetectorImpl(files: files),
            XboxDetectorImpl(discs: readers.xboxDiscs, packages: readers.xboxPackages),
            DiscDetectorImpl(discs: readers.discs, nintendoDiscs: readers.nintendoDiscs, files: files),
            CompressedDiscDetectorImpl(files: files),
            ArchiveDetectorImpl(zips: readers.zips, identifier: identifier, sets: arcadeSets),
            SerialDetectorImpl(),
            FileTypeDetectorImpl(identifier: identifier, files: files),
        ])
    }
}

/// Cartridges and downloads whose dumps start with a header of their own.
struct CartridgeDetectorImpl: GameDetecting {
    private static let headLength = 0x10200
    private static let maxCartridgeSize: Int64 = 128 << 20

    let files: FileDescribing & FilePartReading

    func detect(_ file: URL) -> DetectedGame? {
        guard let size = try? files.describe(file).size,
              let head = (try? files.readPart(of: file, at: 0, count: Self.headLength)).map([UInt8].init) else { return nil }
        // Its cards hold more than any other. Nintendo's logo, as on the Game
        // Boy Advance.
        if Self.bytes(head, at: 0xC0, are: [0x24, 0xFF, 0xAE, 0x51]) { return .certain("nds", fileType: "nds") }
        guard size <= Self.maxCartridgeSize else { return nil }
        return Self.signed(head, fileExtension: file.pathExtension.lowercased())
            ?? Self.sega8Bit(head) ?? Self.superNintendo(head, size: size)
    }

    private static func signed(_ head: [UInt8], fileExtension: String) -> DetectedGame? {
        if has("NES\u{1A}", in: head, at: 0) { return .certain("nes", fileType: "nes") }
        if has("UNIF", in: head, at: 0) { return .certain("nes", fileType: "unf") }
        if has("LYNX\0", in: head, at: 0) { return .certain("lynx", fileType: "lnx") }
        if has("ATARI7800", in: head, at: 1) { return .certain("a7800", fileType: "a78") }
        if bytes(head, at: 0x104, are: [0xCE, 0xED, 0x66, 0x66, 0xCC, 0x0D, 0x00, 0x0B]), head.count > 0x143 {
            // 0x80 also runs on the old Game Boy; its name decides.
            let isColor = head[0x143] == 0xC0 || (head[0x143] == 0x80 && fileExtension != "gb")
            return isColor ? .certain("gbc", fileType: "gbc") : .certain("gb", fileType: "gb")
        }
        if bytes(head, at: 0x04, are: [0x24, 0xFF, 0xAE, 0x51]) { return .certain("gba", fileType: "gba") }
        if bytes(head, at: 0, are: [0x80, 0x37, 0x12, 0x40]) { return .certain("n64", fileType: "z64") }
        if bytes(head, at: 0, are: [0x37, 0x80, 0x40, 0x12]) { return .certain("n64", fileType: "v64") }
        if bytes(head, at: 0, are: [0x40, 0x12, 0x37, 0x80]) { return .certain("n64", fileType: "n64") }
        if ["SEGA MEGA DRIVE", "SEGA GENESIS", " SEGA MEGA DRIVE"].contains(where: { has($0, in: head, at: 0x100) }) {
            return .certain("genesis", fileType: "md")
        }
        if has("COPYRIGHT BY SNK", in: head, at: 0) || has(" LICENSED BY SNK", in: head, at: 0), head.count > 0x23 {
            return head[0x23] == 0x10 ? .certain("ngpc", fileType: "ngc") : .certain("ngp", fileType: "ngp")
        }
        return nil
    }

    private static func sega8Bit(_ head: [UInt8]) -> DetectedGame? {
        for offset in [0x7FF0, 0x3FF0, 0x1FF0] where has("TMR SEGA", in: head, at: offset) {
            return head.count > offset + 15 && (5 ... 7).contains(head[offset + 15] >> 4)
                ? .certain("gamegear", fileType: "gg") : .certain("sms", fileType: "sms")
        }
        return nil
    }

    /// No signature, but a checksum with its complement beside it. Copiers
    /// put 512 bytes before the game.
    private static func superNintendo(_ head: [UInt8], size: Int64) -> DetectedGame? {
        let copier = size % 1024 == 512 ? 512 : 0
        for header in [0x7FC0 + copier, 0xFFC0 + copier] where head.count >= header + 0x20 {
            let complement = Int(head[header + 0x1C]) | Int(head[header + 0x1D]) << 8
            let checksum = Int(head[header + 0x1E]) | Int(head[header + 0x1F]) << 8
            guard complement ^ checksum == 0xFFFF, head[header + 0x15] & 0xE0 == 0x20,
                  head[header ..< header + 0x15].allSatisfy({ $0 >= 0x20 }) else { continue }
            return .certain("snes", fileType: "sfc")
        }
        return nil
    }

    static func has(_ text: String, in bytes: [UInt8], at offset: Int) -> Bool {
        self.bytes(bytes, at: offset, are: Array(text.utf8))
    }

    static func bytes(_ bytes: [UInt8], at offset: Int, are expected: [UInt8]) -> Bool {
        bytes.count >= offset + expected.count && Array(bytes[offset ..< offset + expected.count]) == expected
    }
}

/// Plain disc images, and cue sheets by the tracks they name.
struct DiscDetectorImpl: GameDetecting {
    private static let imageTypes: Set<String> = ["iso", "bin", "img", "mdf", "gcm", "rvz", "gcz", "ciso", "wbfs", "wia", "wad"]
    private static let maxSettingsSize = 64 * 1024

    let discs: DiscFileReading
    let nintendoDiscs: NintendoDiscReading
    let files: FileSystem & FilePartReading

    func detect(_ file: URL) -> DetectedGame? {
        let type = file.pathExtension.lowercased()
        if type == "cue" {
            return CueSheet.trackURLs(of: file, fs: files).lazy.compactMap(detectImage).first
        }
        return Self.imageTypes.contains(type) ? detectImage(file) : nil
    }

    private func detectImage(_ image: URL) -> DetectedGame? {
        if let disc = nintendoDiscs.disc(at: image) {
            return .certain(disc.platform == .wii ? DolphinProvider.wii.key : DolphinProvider.gameCube.key)
        }
        if let console = firstSectorConsole(image) { return .certain(console) }
        if let settings = discs.contents(ofFile: "SYSTEM.CNF", inImage: image, maxBytes: Self.maxSettingsSize) {
            let text = String(decoding: settings, as: UTF8.self)
            let region = DiscSerial.fromSystemCNF(text).flatMap(GameRegion.init(serial:))
            if text.contains("BOOT2") { return .certain("ps2", region: region) }
            if text.contains("BOOT") { return .certain("psx", region: region) }
        }
        let evidence = [("PS3_GAME/PARAM.SFO", "ps3"), ("PSP_GAME/PARAM.SFO", "psp"), ("UMD_DATA.BIN", "psp"), ("PSX.EXE", "psx")]
        return evidence.first { path, _ in
            discs.contents(ofFile: path, inImage: image, maxBytes: 16 << 20) != nil
        }.map { .certain($0.1) }
    }

    /// Sega's discs name their console at the very start; raw images have
    /// 16 bytes before it.
    private func firstSectorConsole(_ image: URL) -> String? {
        guard let head = (try? files.readPart(of: image, at: 0, count: 8192)).map([UInt8].init) else { return nil }
        let signatures = [("SEGA SEGASATURN", "saturn"), ("SEGA SEGAKATANA", "dreamcast"), ("SEGADISCSYSTEM", "segacd")]
        for (text, console) in signatures where [0, 0x10].contains(where: { CartridgeDetectorImpl.has(text, in: head, at: $0) }) {
            return console
        }
        return Data(head).range(of: Data("PC Engine CD-ROM SYSTEM".utf8)) == nil ? nil : "pcenginecd"
    }
}

/// Discs of both Xboxes, and what the Xbox 360 downloads.
struct XboxDetectorImpl: GameDetecting {
    private static let discTypes: Set<String> = ["iso", "xiso"]

    let discs: XboxDiscReading
    let packages: XboxPackageReading

    func detect(_ file: URL) -> DetectedGame? {
        let type = file.pathExtension.lowercased()
        if type.isEmpty {
            return packages.package(at: file).flatMap { $0.isGame ? .certain(MacXenosProvider.console.key) : nil }
        }
        guard Self.discTypes.contains(type) else { return nil }
        return discs.generation(ofDisc: file).map { .certain($0 == .xbox ? "xbox" : MacXenosProvider.console.key) }
    }
}

/// Compressed discs. Their containers tell the kind of disc, not the game.
struct CompressedDiscDetectorImpl: GameDetecting {
    let files: FileDescribing & FilePartReading

    func detect(_ file: URL) -> DetectedGame? {
        switch file.pathExtension.lowercased() {
        case "chd": chd(file)
        case "pbp": pbp(file)
        default: nil
        }
    }

    /// Version 5 lists what is inside as tagged entries.
    private func chd(_ file: URL) -> DetectedGame? {
        guard let head = part(of: file, at: 0, count: 56), head.count == 56,
              CartridgeDetectorImpl.has("MComprHD", in: head, at: 0) else { return nil }
        var offset = Self.be64(head, 48)
        // As many entries as a disc has tracks, at most.
        for _ in 0 ..< 100 where offset > 0 {
            guard let entry = part(of: file, at: offset, count: 16), entry.count == 16 else { return nil }
            switch String(decoding: entry.prefix(4), as: UTF8.self) {
            case "CHGD", "CHGT": return .certain("dreamcast")
            case "DVD ": return .possible(["ps2", "psp"])
            case "CHT2", "CHTR", "CHCD": return .possible(["psx", "saturn", "segacd", "ps2"])
            default: offset = Self.be64(entry, 8)
            }
        }
        return nil
    }

    /// PlayStation games sold for the PSP have a disc image inside.
    private func pbp(_ file: URL) -> DetectedGame? {
        guard let head = part(of: file, at: 0, count: 0x28), head.count == 0x28,
              CartridgeDetectorImpl.has("\0PBP", in: head, at: 0) else { return nil }
        let offset = (0 ..< 4).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64(head[0x24 + $1]) }
        guard let data = part(of: file, at: offset, count: 10) else { return nil }
        return .certain(CartridgeDetectorImpl.has("PSISOIMG", in: data, at: 0) || CartridgeDetectorImpl.has("PSTITLEIMG", in: data, at: 0) ? "psx" : "psp")
    }

    private func part(of file: URL, at offset: UInt64, count: Int) -> [UInt8]? {
        (try? files.readPart(of: file, at: offset, count: count)).map([UInt8].init)
    }

    private static func be64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        (0 ..< 8).reduce(UInt64(0)) { $0 << 8 | UInt64(bytes[offset + $1]) }
    }
}

/// Zips: cartridges by the file inside, DOS games by their programs, and
/// sets of ROM chips by their short names.
struct ArchiveDetectorImpl: GameDetecting {
    let zips: ZipDirectoryReading
    let identifier: LibretroGameIdentifying
    let sets: ArcadeSetNaming

    func detect(_ file: URL) -> DetectedGame? {
        guard file.pathExtension.lowercased() == "zip", let members = zips.members(ofArchive: file), !members.isEmpty else { return nil }
        // A set's chips may end in anything, .md and .gb included.
        let name = file.deletingPathExtension().lastPathComponent.lowercased()
        let owners = (sets.isNeoGeoSet(name) ? ["neogeo"] : []) + (sets.isArcadeSet(name) ? [MAMELauncher.arcadeConsoleKey] : [])
        if owners.count == 1, owners[0] == MAMELauncher.arcadeConsoleKey { return .certain(owners[0]) }
        // Neo Geo sets run in MAME's arcade as well as on the console.
        if !owners.isEmpty { return .possible(["neogeo", MAMELauncher.arcadeConsoleKey]) }
        let systems = LibretroSystem.all.filter { !$0.usesROMSets }
        if let system = identifier.system(of: file, group: nil, among: systems) { return .certain(system.console.key) }
        let types = Set(members.compactMap { $0.path.last }.map { ($0 as NSString).pathExtension.lowercased() })
        if !types.isDisjoint(with: DOSProgramPicker.programExtensions) { return .certain("dos") }
        // Discs are not played out of a zip.
        guard types.isDisjoint(with: LibretroGameIdentifierImpl.shared.union(Self.otherTypes)) else { return nil }
        return .possible([MAMELauncher.arcadeConsoleKey, "neogeo"])
    }

    /// Not found among ROM chips.
    private static let otherTypes: Set<String> = [
        "pdf", "doc", "docx", "rtf", "html", "htm", "jpg", "jpeg", "png", "gif", "mp3", "mp4", "mov", "plist", "swift", "js", "dmg", "pkg",
    ]
}

/// PlayStation serials in file names: "Game (SLUS-20915).iso".
struct SerialDetectorImpl: GameDetecting {
    func detect(_ file: URL) -> DetectedGame? {
        guard let serial = DiscSerial.fromFilename(file.lastPathComponent),
              let digit = serial.split(separator: "-").last?.first else { return nil }
        let console: String? = switch (serial.prefix(4), digit) {
            case ("SLUS", "0"), ("SLES", "0"), ("SCES", "0"), 
                ("SCUS", "9") where !serial.hasPrefix("SCUS-97"): "psx"
        case ("SLUS", "2"), ("SLES", "5"), ("SCES", "5"), ("SCUS", "9"): "ps2"
        case ("ULUS", _), ("ULES", _), ("UCUS", _), ("UCES", _), ("ULJM", _), ("ULJS", _), ("UCJS", _): "psp"
        case ("BLUS", _), ("BLES", _), ("BCUS", _), ("BCES", _), ("BLJM", _), ("BLJS", _), ("BCJS", _): "ps3"
        case ("CUSA", _): PS4GameScannerImpl.console.key
        default: nil
        }
        return console.map { .certain($0, region: GameRegion(serial: serial)) }
    }
}

/// The file type, with the folder the file is in for types that several
/// consoles share.
struct FileTypeDetectorImpl: GameDetecting {
    /// Used by far more than the consoles that read them.
    private static let vague = LibretroGameIdentifierImpl.shared.union(["bin", "img", "mdf", "gz", "zso"])
    private static let maxAtariSize: Int64 = 64 * 1024

    let identifier: LibretroGameIdentifying
    let files: FileDescribing

    func detect(_ file: URL) -> DetectedGame? {
        let type = file.pathExtension.lowercased()
        // Any file at all may have no type.
        guard type != "zip", !type.isEmpty else { return nil }
        let systems = LibretroSystem.all
        if let system = identifier.system(of: file, group: nil, among: systems) { return .certain(system.console.key) }
        if type == "bin" {
            // Raw discs would have been known by their contents.
            guard let size = try? files.describe(file).size, size > 0, size <= Self.maxAtariSize, size.isMultiple(of: 1024) else { return nil }
            return DetectedGame(consoles: ["a2600"], isCertain: false, fileType: "a26")
        }
        // The identifier turned a README.md down.
        guard type != "md" else { return nil }
        let consoles = Self.consoles(reading: type)
        guard !consoles.isEmpty else { return nil }
        return DetectedGame(consoles: consoles, isCertain: consoles.count == 1 && !Self.vague.contains(type))
    }

    /// Every console some player opens such files for, oldest first.
    private static func consoles(reading type: String) -> [String] {
        let builtIn = LibretroSystem.all.filter { $0.extensions.contains(type) }.map(\.console.key)
        let installed = EmulatorBackend.all.filter { $0.bundledExecutable == nil }.flatMap { backend in
            backend.consoles.map(\.key).filter { backend.imports(for: $0).extensions.contains(type) }
        }
        return ConsoleCatalog.oldestFirst(Array(Set(builtIn + installed)).sorted()) { $0 }
    }
}
