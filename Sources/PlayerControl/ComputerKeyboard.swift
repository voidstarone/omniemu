/// The keyboard a computer's game is typed on, for its name in the menus.
/// The others work as well: a computer has one keyboard.
public enum ComputerKeyboard: Codable, Hashable, Sendable {
    /// The Mac's own.
    case builtIn
    /// One that is plugged in or paired, by the name it goes by.
    case external(String)

    /// What a connected input device says of itself.
    public struct Candidate: Equatable, Sendable {
        public var name: String?
        public var isBuiltIn: Bool
        public var isKeyboard: Bool
        public var isMouse: Bool
        /// The same for everything one device registers as.
        public var vendorID: Int
        public var productID: Int
        /// Where it is plugged in.
        public var locationID: Int
        public var serial: String?
        /// Made up by a program or by macOS itself.
        public var isVirtual: Bool

        public init(
            name: String?, isBuiltIn: Bool = false, isKeyboard: Bool, vendorID: Int, productID: Int,
            locationID: Int = 0, serial: String? = nil, isVirtual: Bool = false, isMouse: Bool = false
        ) {
            self.isMouse = isMouse
            self.locationID = locationID
            self.serial = serial
            self.isVirtual = isVirtual
            self.name = name
            self.isBuiltIn = isBuiltIn
            self.isKeyboard = isKeyboard
            self.vendorID = vendorID
            self.productID = productID
        }
    }

    /// The Mac's own keyboard, or else one that is plugged in. Light guns and
    /// mice pass for keyboards too, so those that also point come last.
    public init?(among devices: [Candidate]) {
        let keyboards = devices.filter(\.isKeyboard)
        if keyboards.contains(where: \.isBuiltIn) {
            self = .builtIn
            return
        }
        let pointing = devices.filter { !$0.isKeyboard }
        func points(_ keyboard: Candidate) -> Bool {
            pointing.contains { $0.vendorID == keyboard.vendorID && $0.productID == keyboard.productID }
        }
        func name(of keyboards: [Candidate]) -> String? { keyboards.compactMap(\.name).filter { !$0.isEmpty }.min() }
        guard let name = name(of: keyboards.filter { !points($0) }) ?? name(of: keyboards) else { return nil }
        self = .external(name)
    }
}
