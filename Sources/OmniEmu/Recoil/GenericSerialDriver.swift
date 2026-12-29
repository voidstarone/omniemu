import Foundation

/// JSON plugin: defines a serial light gun brand without writing code.
/// Plugin files live in "<Application Support>/OmniEmu/plugins/*.json" and
/// register as drivers with the recoil system at launch.
///
/// ```json
/// {
///   "typeID": "my-brand",
///   "displayName": "My Brand",
///   "baudRate": 115200,
///   "vendorID": 9999,
///   "productIDs": [4096],
///   "commands": {
///     "enter": "ZS",
///     "exit": "ZX",
///     "recoil": "Z5",
///     "recoilAmmo": "Z{ammo}",
///     "ammo": "L{ammo}",
///     "rumble": "ZZ",
///     "slideHold": "Z0",
///     "slideReturn": "Z6",
///     "screen16x9": "ZW",
///     "screen4x3": "ZN"
///   }
/// }
/// ```
///
/// `{ammo}` is replaced with the bullet count. `recoilAmmo` makes the recoil
/// command carry the ammo count (capability `.ammoInRecoil`); `ammo` is a
/// separate LED-only command (capability `.ammoLED`). Empty strings mean the
/// gun lacks that capability.
struct GenericDriverSpec: Codable, Sendable {
    struct Commands: Codable, Sendable {
        var enter: String = ""
        var exit: String = ""
        var recoil: String = "S"
        var recoilAmmo: String?
        var ammo: String?
        var rumble: String?
        var slideHold: String?
        var slideReturn: String?
        var screen16x9: String?
        var screen4x3: String?
    }

    var typeID: String
    var displayName: String
    var baudRate: Int = 115200
    /// Decimal vendor id for detection; omitted = no VID-based detection.
    var vendorID: Int?
    var productIDs: [Int]?
    var commands: Commands
}

final class GenericSerialDriver: LightGunDriver {
    let spec: GenericDriverSpec
    private let scanner: PortScanning
    private let makeSerial: () -> SerialPortWriting

    var typeID: String { spec.typeID }
    var displayName: String { spec.displayName }
    var baudRate: Int { spec.baudRate }

    init(spec: GenericDriverSpec, scanner: PortScanning, makeSerial: @escaping () -> SerialPortWriting) {
        self.spec = spec
        self.scanner = scanner
        self.makeSerial = makeSerial
    }

    func detect(claimedPaths: Set<String>) -> [GunDeviceDescriptor] {
        guard let vendor = spec.vendorID else { return [] }
        let products = spec.productIDs.map(Set.init)
        return scanner.scan(vendorID: vendor, productIDs: products)
            .filter { !claimedPaths.contains($0.path) }
            .map { port in
                GunDeviceDescriptor(
                    driverTypeID: spec.typeID,
                    serialPath: port.path,
                    vendorID: port.vendorID,
                    productID: port.productID,
                    locationID: port.locationID
                )
            }
    }

    func makeDevice(descriptor: GunDeviceDescriptor) -> LightGunDevice {
        GenericSerialDevice(descriptor: descriptor, baudRate: baudRate, spec: spec, serial: makeSerial())
    }
}

final class GenericSerialDevice: SerialLightGunDevice, LightGunDevice {
    private let commands: GenericDriverSpec.Commands

    init(descriptor: GunDeviceDescriptor, baudRate: Int, spec: GenericDriverSpec, serial: SerialPortWriting) {
        self.commands = spec.commands
        var capabilities: Set<RecoilCapability> = [.recoil]
        if Self.nonEmpty(spec.commands.recoilAmmo) != nil { capabilities.insert(.ammoInRecoil) }
        if Self.nonEmpty(spec.commands.ammo) != nil { capabilities.insert(.ammoLED) }
        if Self.nonEmpty(spec.commands.slideHold) != nil && Self.nonEmpty(spec.commands.slideReturn) != nil { capabilities.insert(.slideControl) }
        if Self.nonEmpty(spec.commands.rumble) != nil { capabilities.insert(.rumble) }
        if Self.nonEmpty(spec.commands.screen16x9) != nil && Self.nonEmpty(spec.commands.screen4x3) != nil { capabilities.insert(.screenMode) }
        super.init(descriptor: descriptor, capabilities: capabilities, baudRate: baudRate, serial: serial)
    }

    func perform(_ action: GunAction) throws {
        let text: String?
        switch action {
        case .enterControlMode: text = emptyAsNil(commands.enter)
        case .exitControlMode: text = emptyAsNil(commands.exit)
        case .recoil(let ammo):
            if let template = Self.nonEmpty(commands.recoilAmmo) {
                text = render(template, ammo: ammo ?? RecoilDefaults.clipSize)
            } else {
                text = emptyAsNil(commands.recoil)
            }
        case .ledAmmo(let count): text = Self.nonEmpty(commands.ammo).map { render($0, ammo: count) }
        case .rumble: text = emptyAsNil(commands.rumble ?? "")
        case .slideHold: text = emptyAsNil(commands.slideHold ?? "")
        case .slideReturn: text = emptyAsNil(commands.slideReturn ?? "")
        case .screen16x9: text = emptyAsNil(commands.screen16x9 ?? "")
        case .screen4x3: text = emptyAsNil(commands.screen4x3 ?? "")
        }
        if let text {
            try write(text)
        }
    }

    private func render(_ template: String, ammo: Int) -> String {
        template.replacingOccurrences(of: "{ammo}", with: String(min(max(ammo, 0), 255)))
    }

    /// Empty strings mean the gun lacks that command; treat them as absent.
    private static func nonEmpty(_ command: String?) -> String? {
        guard let command, !command.isEmpty else { return nil }
        return command
    }

    private func emptyAsNil(_ text: String) -> String? {
        text.isEmpty ? nil : text
    }
}

/// Loads JSON plugin files from the plugins directory.
enum GenericDriverLoader {
    static func pluginsDirectory(paths: AppPaths) -> URL {
        paths.supportDirectory.appendingPathComponent("plugins", isDirectory: true)
    }

    /// Parses every "<name>.json" file into driver specs. Invalid files are
    /// reported through `onError` and skipped.
    static func load(paths: AppPaths, files disk: FileReading, onError: @escaping (String, Error) -> Void) -> [GenericDriverSpec] {
        let directory = pluginsDirectory(paths: paths)
        let decoder = JSONDecoder()
        var specs: [GenericDriverSpec] = []
        let files: [URL]
        do {
            files = try disk.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [])
        } catch {
            // A missing plugins directory simply means no plugins are installed.
            let nsError = error as NSError
            if nsError.domain != NSCocoaErrorDomain || nsError.code != NSFileReadNoSuchFileError {
                onError(directory.lastPathComponent, error)
            }
            files = []
        }
        for url in files where url.pathExtension.lowercased() == "json" {
            do {
                let data = try disk.readData(from: url)
                specs.append(try decoder.decode(GenericDriverSpec.self, from: data))
            } catch {
                onError(url.lastPathComponent, error)
            }
        }
        return specs
    }
}
