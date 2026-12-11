import Foundation
import IOKit.hid

/// The facts about one HID element the device classifiers decide on,
/// copied out of the `IOHIDElement` so the decisions are plain value
/// logic that tests can drive without hardware.
struct HIDElementDescription: Equatable, Sendable {
    let usagePage: UInt32
    let usage: UInt32
    /// Unique per device, not globally: two identical guns share values.
    let cookie: UInt32
    let logicalMin: Int
    let logicalMax: Int

    init(usagePage: UInt32, usage: UInt32, cookie: UInt32 = 0, logicalMin: Int = 0, logicalMax: Int = 0) {
        self.usagePage = usagePage
        self.usage = usage
        self.cookie = cookie
        self.logicalMin = logicalMin
        self.logicalMax = logicalMax
    }

    init(_ element: IOHIDElement) {
        self.init(usagePage: IOHIDElementGetUsagePage(element),
                  usage: IOHIDElementGetUsage(element),
                  cookie: IOHIDElementGetCookie(element),
                  logicalMin: IOHIDElementGetLogicalMin(element),
                  logicalMax: IOHIDElementGetLogicalMax(element))
    }
}
