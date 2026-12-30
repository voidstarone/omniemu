/// Finds the names the user gave to the connected pads.
protocol PadOwnNaming: Sendable {
    /// By the name of the model. Blocking, but short.
    func ownNames() -> [String: String]
}

struct PadOwnNamesImpl: PadOwnNaming {
    private let pads: HIDPadListing
    private let bluetooth: BluetoothNameReading

    init(pads: HIDPadListing, bluetooth: BluetoothNameReading) {
        self.pads = pads
        self.bluetooth = bluetooth
    }

    /// The Game Controller framework tells a pad's model and no address, so
    /// of several of a model nobody knows which is which: they get none.
    func ownNames() -> [String: String] {
        let models = Dictionary(grouping: pads.attached(), by: \.name)
            .compactMapValues { pads in Set(pads.map(\.reference.serial)).count == 1 ? pads[0].reference.serial : nil }
        guard !models.isEmpty else { return [:] }
        let names = bluetooth.names()
        return models.compactMapValues { names[$0] }
    }
}
