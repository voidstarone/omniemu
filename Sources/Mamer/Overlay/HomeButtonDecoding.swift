import Foundation
import GunIdentity
import IOKit.hid

/// How a pad's Home button can be read from raw HID.
enum HomeButtonEncoding: Equatable, Sendable {
    /// Sony pads: a bit in a report whose layout the HID descriptor does
    /// not describe.
    case dualSenseReport
    case dualShock4Report
    /// Xbox pads: an ordinary HID element.
    case element

    static func of(vendorID: Int, productID: Int) -> HomeButtonEncoding? {
        switch (vendorID, productID) {
        case (0x054C, 0x0CE6), (0x054C, 0x0DF2): // DualSense, DualSense Edge
            .dualSenseReport
        case (0x054C, 0x05C4), (0x054C, 0x09CC), (0x054C, 0x0BA0): // DualShock 4 v1, v2, USB adapter
            .dualShock4Report
        case (VirtualGunIdentity.padVendorID, VirtualGunIdentity.padProductID):
            // The gun driver's virtual pads borrow this Xbox 360 identity.
            nil
        case (0x045E, _):
            .element
        default:
            nil
        }
    }
}

/// Finds the PS button in Sony input reports. `report` starts with the
/// report ID, as IOKit delivers it.
enum SonyHomeButtonReport {
    /// Whether the PS button is down; nil for a report that does not carry
    /// the buttons.
    static func isPressed(in report: UnsafeBufferPointer<UInt8>, encoding: HomeButtonEncoding) -> Bool? {
        guard let id = report.first,
              let offset = buttonOffset(reportID: id, length: report.count, encoding: encoding),
              offset < report.count else { return nil }
        return report[offset] & 0x01 != 0
    }

    private static func buttonOffset(reportID: UInt8, length: Int, encoding: HomeButtonEncoding) -> Int? {
        /// Longest form of the short Bluetooth report pads send until a
        /// client asks for the full one.
        let shortReportLimit = 20
        switch (encoding, reportID) {
        case (.dualSenseReport, 0x31): return 11 // Bluetooth, full
        case (.dualSenseReport, 0x01): return length > shortReportLimit ? 10 : 7
        case (.dualShock4Report, 0x11): return 9 // Bluetooth, full
        case (.dualShock4Report, 0x01): return 7
        default: return nil
        }
    }
}

/// Recognises the Xbox button among HID elements. Firmware generations
/// disagree on its usage.
enum HomeButtonElement {
    static func matches(usagePage: UInt32, usage: UInt32) -> Bool {
        switch (Int(usagePage), Int(usage)) {
        case (kHIDPage_Consumer, kHIDUsage_Csmr_ACHome),
             (kHIDPage_GenericDesktop, kHIDUsage_GD_SystemMainMenu),
             (kHIDPage_Button, 13):
            true
        default:
            false
        }
    }
}
