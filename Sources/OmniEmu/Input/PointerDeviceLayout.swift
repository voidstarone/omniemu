import HIDAccess
import Foundation

/// Which elements of a HID device drive a cursor, as indices into the
/// element list the layout was classified from.
struct PointerDeviceLayout: Equatable, Sendable {
    /// One pointer axis: where its element sits and how it reports.
    struct Axis: Equatable, Sendable {
        let elementIndex: Int
        let logicalMin: Int
        let logicalMax: Int
        /// Absolute axes (guns) report positions, relative ones (mice)
        /// report deltas; see `HIDElementDescription.isAbsolute`.
        let isAbsolute: Bool
    }

    /// Whether the device gets a device cursor.
    enum Tracking: Equatable, Sendable {
        /// No X and no Y element: not a pointer at all.
        case notAPointer
        /// Only relative axes (a mouse): followed through the system
        /// cursor instead, because raw deltas cannot reconstruct an
        /// absolute screen position.
        case relativeOnly
        case tracked
    }

    /// First Generic Desktop X / Y element, nil when the device has none.
    var x: Axis?
    var y: Axis?
    /// Every Button-page element, in descriptor order.
    var buttonIndices: [Int] = []

    var tracking: Tracking {
        guard x != nil || y != nil else { return .notAPointer }
        // A missing axis counts as absolute, so a device with a single
        // relative axis and no partner is still tracked. That is how the
        // tracker has always decided; no known device depends on it.
        let xAbsolute = x?.isAbsolute ?? true
        let yAbsolute = y?.isAbsolute ?? true
        return xAbsolute || yAbsolute ? .tracked : .relativeOnly
    }

    /// Indices of every element whose values the tracker routes.
    var routedElementIndices: [Int] {
        buttonIndices + [x?.elementIndex, y?.elementIndex].compactMap { $0 }
    }
}
