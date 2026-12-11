import Foundation
import IOKit.hid
import GunCalibrationLib

/// Decides from a device's element descriptions which elements are its
/// pointer axes and buttons, and whether each axis is absolute. Pure: it
/// sees plain `HIDElementDescription` values, never an `IOHIDElement`.
enum PointerDeviceClassifier {
    static func layout(of elements: [HIDElementDescription]) -> PointerDeviceLayout {
        var layout = PointerDeviceLayout()
        for (index, element) in elements.enumerated() {
            switch PointerInputKind(usagePage: element.usagePage, usage: element.usage) {
            case .axis(.x) where layout.x == nil:
                layout.x = axis(at: index, element)
            case .axis(.y) where layout.y == nil:
                layout.y = axis(at: index, element)
            case .axis, .keyboard, .other:
                break
            case .button, .otherButton:
                layout.buttonIndices.append(index)
            }
        }
        return layout
    }

    private static func axis(at index: Int, _ element: HIDElementDescription) -> PointerDeviceLayout.Axis {
        PointerDeviceLayout.Axis(
            elementIndex: index,
            logicalMin: element.logicalMin,
            logicalMax: element.logicalMax,
            isAbsolute: IOHIDDeviceInfo.isAbsolute(logicalMin: element.logicalMin, logicalMax: element.logicalMax)
        )
    }
}
