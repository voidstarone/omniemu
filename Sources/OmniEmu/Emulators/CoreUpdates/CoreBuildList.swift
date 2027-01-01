import CryptoKit
import Foundation

/// The builds of our cores that are out, as Scripts/list-core.sh writes them.
struct CoreBuildList: Equatable, Sendable, Decodable {
    struct Entry: Equatable, Sendable, Decodable {
        let name: String
        let build: Int
        let sha256: String
        let size: Int64
        /// The first OmniEmu that can use the build; nil when any can.
        var needsApp: String?
        /// The first macOS that can load it.
        var needsMacOS: String?
        /// The zip holds the folder "<name>_libretro_libs".
        var hasLibraries: Bool?
    }

    let cores: [Entry]
}

/// Reads a list only when it is signed with OmniEmu's own key, the one its
/// updates are signed with: a core is code that runs on the user's Mac.
struct SignedCoreBuildListReader: Sendable {
    /// Ed25519, 32 bytes.
    let publicKey: Data

    private struct Envelope: Decodable {
        /// The list exactly as it was signed.
        let list: Data
        let signature: Data
    }

    func list(in data: Data) -> CoreBuildList? {
        let decoder = JSONDecoder()
        guard let envelope = try? decoder.decode(Envelope.self, from: data),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(envelope.signature, for: envelope.list) else { return nil }
        return try? decoder.decode(CoreBuildList.self, from: envelope.list)
    }
}

protocol CoreBuildListFetching: Sendable {
    /// Nil when there is none to be had, or it is not to be trusted.
    func fetch() async -> CoreBuildList?
}

struct CoreBuildListFetcherImpl: CoreBuildListFetching {
    /// One release holds the list for good; only its file changes.
    static let url = URL(string: "https://github.com/voidstarone/omniemu/releases/download/cores/cores.json")!

    let http: HTTPClient
    let reader: SignedCoreBuildListReader

    func fetch() async -> CoreBuildList? {
        guard case .ok(let data) = await http.get(Self.url) else { return nil }
        guard let list = reader.list(in: data) else {
            NSLog("OmniEmu: the list of cores is not signed by OmniEmu, so it was not used")
            return nil
        }
        return list
    }
}

/// "1.10" comes after "1.9", and "14" is "14.0".
struct DottedVersion: Comparable, Sendable {
    private let parts: [Int]

    init(_ text: String) {
        var parts = text.split(separator: ".").map { Int($0) ?? 0 }
        while parts.last == 0 { parts.removeLast() }
        self.parts = parts
    }

    static func < (one: DottedVersion, other: DottedVersion) -> Bool { one.parts.lexicographicallyPrecedes(other.parts) }
}

/// What a published build must run on.
struct CoreHost: Sendable {
    let app: DottedVersion
    let macOS: DottedVersion
    /// Our builds are for Apple silicon only.
    let isAppleSilicon: Bool

    func canUse(_ entry: CoreBuildList.Entry) -> Bool {
        isAppleSilicon
            && entry.needsApp.map { DottedVersion($0) <= app } ?? true
            && entry.needsMacOS.map { DottedVersion($0) <= macOS } ?? true
    }
}

/// Adds the published builds to those OmniEmu came with. A core that comes
/// from libretro makes way for ours as soon as there is one.
@MainActor
final class CoreBuildCatalogImpl: CoreBuildKnowing {
    private let host: CoreHost
    private var entries: [String: [CoreBuildList.Entry]] = [:]

    init(host: CoreHost) {
        self.host = host
    }

    func take(_ list: CoreBuildList) {
        entries = Dictionary(grouping: list.cores.filter(host.canUse), by: \.name)
    }

    /// Never one older than OmniEmu came with, so an old list does no harm.
    func newestBuild(of core: LibretroCoreID) -> LibretroCoreBuild? {
        guard core.source != nil else { return nil }
        guard let newest = entries[core.name]?.max(by: { $0.build < $1.build }), newest.build > core.release?.number ?? 0 else { return core.release }
        var build = LibretroCoreBuild.core(core.name, build: newest.build, sha256: newest.sha256, size: newest.size)
        if newest.hasLibraries == true { build.librariesFolder = "\(core.name)_libretro_libs" }
        return build
    }
}
