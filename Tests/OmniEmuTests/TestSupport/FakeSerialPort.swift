import Foundation
@testable import OmniEmu

/// Captures bytes instead of touching hardware.
final class FakeSerialPort: SerialPortWriting {
    private(set) var openedWith: (path: String, baud: Int)?
    private(set) var writes: [[UInt8]] = []
    private(set) var closed = false
    /// When true, `open` throws like a port that cannot be opened.
    var failOpen = false

    func open(path: String, baud: Int) throws {
        if failOpen {
            throw RecoilError.serialOpenFailed(path: path, errno: 5)
        }
        openedWith = (path, baud)
    }

    func write(_ bytes: [UInt8]) throws { writes.append(bytes) }
    func close() { closed = true }
}
