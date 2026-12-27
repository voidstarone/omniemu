import AppKit
import SceneKit

/// Interactive 3D model of a controller. Clicking a control selects it,
/// dragging turns the model, and controls glow while selected or pressed.
/// It knows nothing about bindings: owners speak in the control ids of the
/// `ControllerModelDescriptor`.
@MainActor
final class ControllerModelView: SCNView {
    /// Fired when the user clicks a control, with its id.
    var onSelect: ((String) -> Void)?

    /// The control shown as selected; the model turns to reveal it.
    var selectedControlID: String? {
        didSet {
            guard selectedControlID != oldValue else { return }
            updateGlow()
            if let id = selectedControlID, let control = descriptor.control(id: id) {
                turn(to: control.viewAngle ?? descriptor.restAngle, animated: animatesTurns)
            }
        }
    }

    /// Controls held down on the real device.
    var pressedControlIDs: Set<String> = [] {
        didSet {
            if pressedControlIDs != oldValue { updateGlow() }
        }
    }

    /// Whether the model visibly swings round to a newly selected control.
    var animatesTurns = true

    /// False when the model file is missing or unreadable.
    private(set) var hasModel = false

    private let descriptor: ControllerModelDescriptor
    /// Turned by dragging; the model hangs centred underneath. The tilt is
    /// a node of its own, outside the turntable, so that it always leans
    /// the model toward the viewer, whichever side is showing.
    private let turntable = SCNNode()
    private let tilt = SCNNode()
    private var controlNodes: [String: [SCNNode]] = [:]
    private var materials: [String: [TintableMaterial]] = [:]
    private var angle = ControllerViewAngle()
    private var dragged = false

    /// A material that can take a highlight colour and give its own back.
    /// The base colour is replaced, not just lit: light added to white
    /// plastic would only make it whiter.
    private struct TintableMaterial {
        let material: SCNMaterial
        private let original: Any?

        init(_ material: SCNMaterial) {
            self.material = material
            original = material.diffuse.contents
        }

        func show(_ color: NSColor?) {
            material.diffuse.contents = color ?? original
            material.emission.contents = color?.blended(withFraction: 0.5, of: .black) ?? NSColor.black
        }
    }

    /// Name prefix the model scripts give letters and symbols on controls.
    private static let legendPrefix = "legend_"

    private enum Tuning {
        static let degreesPerPoint = 0.5
        static let pitchLimit = 85.0
        static let fieldOfView = 26.0
        /// Room left around the model, relative to its size.
        static let margin = 1.12
        static let turnDuration = 0.35
    }

    init(descriptor: ControllerModelDescriptor, bundle: Bundle = .main) {
        self.descriptor = descriptor
        super.init(frame: .zero, options: nil)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        antialiasingMode = .multisampling4X
        autoenablesDefaultLighting = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("3D model of the \(descriptor.displayName)")
        loadModel(from: bundle)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Ids of the controls whose every node exists in the loaded model.
    var resolvedControlIDs: Set<String> {
        Set(descriptor.controls.filter { controlNodes[$0.id]?.count == $0.nodeNames.count }.map(\.id))
    }

    // MARK: - Scene

    private func loadModel(from bundle: Bundle) {
        let stage = SCNScene()
        scene = stage
        guard let url = bundle.url(forResource: descriptor.resourceName, withExtension: "usdz"),
              let loaded = try? SCNScene(url: url, options: nil) else {
            NSLog("Mamer controller model missing: %@", descriptor.resourceName)
            return
        }
        let model = SCNNode()
        for child in loaded.rootNode.childNodes {
            model.addChildNode(child)
        }
        let (low, high) = model.boundingBox
        model.position = SCNVector3(-(low.x + high.x) / 2, -(low.y + high.y) / 2, -(low.z + high.z) / 2)
        turntable.addChildNode(model)
        tilt.addChildNode(turntable)
        stage.rootNode.addChildNode(tilt)
        addCamera(to: stage, width: high.x - low.x, height: high.y - low.y, depth: high.z - low.z)
        for control in descriptor.controls {
            let nodes = control.nodeNames.compactMap { model.childNode(withName: $0, recursively: true) }
            controlNodes[control.id] = nodes
            materials[control.id] = nodes.flatMap(Self.makeMaterialsUnique).map(TintableMaterial.init)
        }
        turn(to: descriptor.restAngle, animated: false)
        hasModel = true
    }

    private func addCamera(to stage: SCNScene, width: CGFloat, height: CGFloat, depth: CGFloat) {
        let camera = SCNCamera()
        camera.fieldOfView = Tuning.fieldOfView
        camera.projectionDirection = .vertical
        camera.automaticallyAdjustsZRange = true
        let node = SCNNode()
        node.camera = camera
        // Frames the taller of the model's height and its width as seen in
        // the 3:2 view the owners lay out.
        let extent = Swift.max(height, width / 1.5) * Tuning.margin
        let distance = extent / 2 / tan(Tuning.fieldOfView / 2 * .pi / 180) + depth / 2
        node.position = SCNVector3(0, 0, distance)
        stage.rootNode.addChildNode(node)
        pointOfView = node
    }

    /// The model file shares materials between parts; a control needs its
    /// own copies to glow alone.
    private static func makeMaterialsUnique(under root: SCNNode) -> [SCNMaterial] {
        var result: [SCNMaterial] = []
        root.enumerateHierarchy { node, _ in
            // Printed legends keep their colour so a lit button stays readable.
            guard node.parent?.name?.hasPrefix(legendPrefix) != true,
                  let geometry = node.geometry?.copy() as? SCNGeometry else { return }
            geometry.materials = geometry.materials.compactMap { $0.copy() as? SCNMaterial }
            node.geometry = geometry
            result += geometry.materials
        }
        return result
    }

    private func updateGlow() {
        for (id, parts) in materials {
            let color: NSColor? = if pressedControlIDs.contains(id) {
                .systemGreen
            } else if id == selectedControlID {
                .controlAccentColor
            } else {
                nil
            }
            for part in parts {
                part.show(color)
            }
        }
    }

    private func turn(to newAngle: ControllerViewAngle, animated: Bool = true) {
        angle = newAngle
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? Tuning.turnDuration : 0
        tilt.eulerAngles.x = newAngle.pitch * .pi / 180
        turntable.eulerAngles.y = newAngle.yaw * .pi / 180
        SCNTransaction.commit()
    }

    // MARK: - Mouse

    /// The control under a point in view coordinates.
    func controlID(at point: NSPoint) -> String? {
        var node = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first?.node
        while let current = node {
            if let match = descriptor.controls.first(where: { controlNodes[$0.id]?.contains(current) == true }) {
                return match.id
            }
            node = current.parent
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        dragged = true
        let pitch = angle.pitch + event.deltaY * Tuning.degreesPerPoint
        turn(
            to: ControllerViewAngle(
                yaw: angle.yaw + event.deltaX * Tuning.degreesPerPoint,
                pitch: Swift.min(Swift.max(pitch, -Tuning.pitchLimit), Tuning.pitchLimit)
            ),
            animated: false
        )
    }

    override func mouseUp(with event: NSEvent) {
        guard !dragged, let id = controlID(at: convert(event.locationInWindow, from: nil)) else { return }
        onSelect?(id)
    }
}
