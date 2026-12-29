import AppKit
import SceneKit

/// Which segments of a seven-segment digit light for each numeral. Pure,
/// so the digit shapes are unit-testable without a scene.
enum SevenSegment: CaseIterable, Sendable {
    /// Conventional naming: `a` top, then clockwise `b` `c` `d` `e` `f`,
    /// with `g` the middle bar.
    case a, b, c, d, e, f, g

    static func segments(for digit: Int) -> Set<SevenSegment> {
        switch digit {
        case 0: return [.a, .b, .c, .d, .e, .f]
        case 1: return [.b, .c]
        case 2: return [.a, .b, .g, .e, .d]
        case 3: return [.a, .b, .g, .c, .d]
        case 4: return [.f, .g, .b, .c]
        case 5: return [.a, .f, .g, .c, .d]
        case 6: return [.a, .f, .g, .e, .c, .d]
        case 7: return [.a, .b, .c]
        case 8: return Set(allCases)
        case 9: return [.a, .b, .c, .d, .f, .g]
        default: return []
        }
    }

    /// The decimal digits of `value`, most significant first, padded with
    /// zeros to `count` places. Values outside the displayable range clamp.
    static func digits(of value: Int, count: Int) -> [Int] {
        var remaining = min(max(value, 0), Int(pow(10, Double(count))) - 1)
        var result: [Int] = []
        for _ in 0..<count {
            result.insert(remaining % 10, at: 0)
            remaining /= 10
        }
        return result
    }
}

/// A red LED seven-segment readout in a dark housing, lying in the deck
/// plane and centered on its node's origin. Unlit segments stay faintly
/// visible, like a real display. Authored in deck reference units.
@MainActor
final class SevenSegmentDisplayNode {
    let node = SCNNode()

    /// The number currently shown.
    private(set) var value = 0

    private let digitCount: Int
    /// Segment nodes per digit, most significant digit first.
    private var segmentNodes: [[SevenSegment: SCNNode]] = []
    private let litMaterial = SevenSegmentDisplayNode.ledMaterial(
        NSColor(calibratedRed: 1.0, green: 0.13, blue: 0.06, alpha: 1)
    )
    private let unlitMaterial = SevenSegmentDisplayNode.ledMaterial(
        NSColor(calibratedRed: 0.17, green: 0.025, blue: 0.02, alpha: 1)
    )

    private static let digitWidth: CGFloat = 9
    private static let digitHeight: CGFloat = 18
    private static let segmentThickness: CGFloat = 2.2
    private static let digitSpacing: CGFloat = 14
    private static let housingMargin: CGFloat = 4.5

    /// Footprint of a display with `digits` places.
    static func size(digits: Int) -> CGSize {
        CGSize(
            width: CGFloat(digits - 1) * digitSpacing + digitWidth + 2 * housingMargin,
            height: digitHeight + 2 * housingMargin
        )
    }

    init(digits: Int = 2) {
        digitCount = digits
        let size = Self.size(digits: digits)

        let housing = SCNNode(geometry: SCNBox(width: size.width, height: size.height, length: 1.2, chamferRadius: 1.5))
        let housingMaterial = SCNMaterial()
        housingMaterial.diffuse.contents = NSColor(calibratedRed: 0.035, green: 0.01, blue: 0.01, alpha: 1)
        housingMaterial.specular.contents = NSColor(calibratedWhite: 0.5, alpha: 1)
        housing.geometry?.materials = [housingMaterial]
        node.addChildNode(housing)

        for index in 0..<digits {
            let digit = SCNNode()
            digit.position = SCNVector3((CGFloat(index) - CGFloat(digits - 1) / 2) * Self.digitSpacing, 0, 0.75)
            var segments: [SevenSegment: SCNNode] = [:]
            for segment in SevenSegment.allCases {
                let segmentNode = Self.makeSegment(segment)
                digit.addChildNode(segmentNode)
                segments[segment] = segmentNode
            }
            node.addChildNode(digit)
            segmentNodes.append(segments)
        }
        show(0)
    }

    /// Lights the segments for `value`, zero-padded.
    func show(_ value: Int) {
        self.value = value
        for (segments, digit) in zip(segmentNodes, SevenSegment.digits(of: value, count: digitCount)) {
            let lit = SevenSegment.segments(for: digit)
            for (segment, segmentNode) in segments {
                segmentNode.geometry?.materials = [lit.contains(segment) ? litMaterial : unlitMaterial]
            }
        }
    }

    private static func makeSegment(_ segment: SevenSegment) -> SCNNode {
        let halfWidth = digitWidth / 2
        let halfHeight = digitHeight / 2
        let barLength = digitWidth - segmentThickness
        let postLength = halfHeight - segmentThickness
        let horizontal: Bool
        let position: SCNVector3
        switch segment {
        case .a: (horizontal, position) = (true, SCNVector3(0, halfHeight, 0))
        case .g: (horizontal, position) = (true, SCNVector3(0, 0, 0))
        case .d: (horizontal, position) = (true, SCNVector3(0, -halfHeight, 0))
        case .f: (horizontal, position) = (false, SCNVector3(-halfWidth, halfHeight / 2, 0))
        case .b: (horizontal, position) = (false, SCNVector3(halfWidth, halfHeight / 2, 0))
        case .e: (horizontal, position) = (false, SCNVector3(-halfWidth, -halfHeight / 2, 0))
        case .c: (horizontal, position) = (false, SCNVector3(halfWidth, -halfHeight / 2, 0))
        }
        let box = SCNBox(
            width: horizontal ? barLength : segmentThickness,
            height: horizontal ? segmentThickness : postLength,
            length: 0.4,
            chamferRadius: 0.2
        )
        let segmentNode = SCNNode(geometry: box)
        segmentNode.position = position
        return segmentNode
    }

    /// Self-lit: an LED's brightness does not depend on the scene lights.
    private static func ledMaterial(_ color: NSColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        return material
    }
}
