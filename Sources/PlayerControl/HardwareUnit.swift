import Foundation

/// One keyboard or mouse that is plugged in or paired, by what the hardware
/// says of itself.
public struct HardwareUnit: Codable, Hashable, Sendable {
    public var vendorID: Int
    public var productID: Int
    /// Where it is plugged in. Tells two of a model apart, as makers often
    /// give all of them the same serial number.
    public var locationID: Int
    public var serial: String?

    public init(vendorID: Int, productID: Int, locationID: Int, serial: String? = nil) {
        self.vendorID = vendorID
        self.productID = productID
        self.locationID = locationID
        self.serial = serial?.isEmpty == false ? serial : nil
    }

    func isSameModel(as other: HardwareUnit) -> Bool {
        vendorID == other.vendorID && productID == other.productID
    }
}

/// Written in hexadecimal as "4c-26c-14100000-616263": the maker, the model,
/// the place and the serial number's bytes.
extension HardwareUnit {
    public var text: String {
        let serial = (serial ?? "").utf8.map { String(format: "%02x", $0) }.joined()
        return [vendorID, productID, locationID].map { String($0, radix: 16) }.joined(separator: "-") + "-" + serial
    }

    public init?(text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        let numbers = parts.prefix(3).compactMap { Int($0, radix: 16) }
        guard parts.count == 4, numbers.count == 3, parts[3].count.isMultiple(of: 2) else { return nil }
        let digits = Array(parts[3])
        let bytes = stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0 ... $0 + 1]), radix: 16) }
        guard bytes.count * 2 == digits.count else { return nil }
        self.init(
            vendorID: numbers[0], productID: numbers[1], locationID: numbers[2], serial: String(decoding: bytes, as: UTF8.self)
        )
    }
}

/// A device that is found again where it was plugged in elsewhere.
public protocol Rediscoverable: Equatable {
    /// Nil for one that cannot be moved.
    var unit: HardwareUnit? { get }
}

extension HardwareUnit: Rediscoverable {
    public var unit: HardwareUnit? { self }
}

extension Array where Element: Rediscoverable {
    /// Finds everyone's device among the connected ones: the very same first,
    /// then one with its serial number, then any of the model that nobody else
    /// has.
    public func matching(_ wanted: [Int: Element]) -> [Int: Element] {
        var free = self
        var found: [Int: Element] = [:]
        func isSameModel(_ one: Element, _ other: Element) -> Bool {
            guard let one = one.unit, let other = other.unit else { return false }
            return one.isSameModel(as: other)
        }
        let rules: [(Element, Element) -> Bool] = [
            { $0 == $1 },
            { isSameModel($0, $1) && $0.unit?.serial != nil && $0.unit?.serial == $1.unit?.serial },
            isSameModel,
        ]
        for rule in rules {
            for (player, device) in wanted.sorted(by: { $0.key < $1.key }) where found[player] == nil {
                guard let index = free.firstIndex(where: { rule($0, device) }) else { continue }
                found[player] = free.remove(at: index)
            }
        }
        return found
    }
}
