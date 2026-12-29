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

    /// Whether the selected control glows. Off for owners that point it
    /// out themselves with `point(forInputID:)`.
    var highlightsSelection = true

    /// Fired when the user has turned the model, which moves its controls.
    var onTurn: (() -> Void)?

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
    private var modelSize = SCNVector3Zero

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
        /// Assumed until the view has a size.
        static let usualAspect = 1.5
        static let turnDuration = 0.35
        /// How far from a stick's centre each of its directions is, in points.
        static let directionOffset = 16.0
    }

    init(descriptor: ControllerModelDescriptor, bundle: Bundle, region: ConsoleNameRegion = ConsoleNames.standard.region) {
        self.descriptor = descriptor
        super.init(frame: .zero, options: nil)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        antialiasingMode = .multisampling4X
        autoenablesDefaultLighting = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "3D model of the \(descriptor.displayName(in: region))"))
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
            NSLog("OmniEmu controller model missing: %@", descriptor.resourceName)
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
        modelSize = SCNVector3(high.x - low.x, high.y - low.y, high.z - low.z)
        addCamera(to: stage)
        for control in descriptor.controls {
            let nodes = control.nodeNames.compactMap { model.childNode(withName: $0, recursively: true) }
            controlNodes[control.id] = nodes
        }
        // Motions share nodes, which must get their own materials once.
        var materialsByNode: [SCNNode: [TintableMaterial]] = [:]
        for node in Set(controlNodes.values.joined()) {
            materialsByNode[node] = Self.makeMaterialsUnique(under: node).map(TintableMaterial.init)
        }
        materials = controlNodes.mapValues { $0.flatMap { materialsByNode[$0] ?? [] } }
        turn(to: descriptor.restAngle, animated: false)
        hasModel = true
    }

    private func addCamera(to stage: SCNScene) {
        let camera = SCNCamera()
        camera.fieldOfView = Tuning.fieldOfView
        camera.projectionDirection = .vertical
        camera.automaticallyAdjustsZRange = true
        let node = SCNNode()
        node.camera = camera
        stage.rootNode.addChildNode(node)
        pointOfView = node
        frameModel()
    }

    override func layout() {
        super.layout()
        frameModel()
    }

    /// Moves the camera so the whole model, in its resting pose, fits the
    /// view whatever its shape.
    private func frameModel() {
        let yaw = abs(descriptor.restAngle.yaw) * .pi / 180, pitch = abs(descriptor.restAngle.pitch) * .pi / 180
        let width = modelSize.x * cos(yaw) + modelSize.z * sin(yaw)
        let turnedDepth = modelSize.z * cos(yaw) + modelSize.x * sin(yaw)
        let height = modelSize.y * cos(pitch) + turnedDepth * sin(pitch)
        let depth = turnedDepth * cos(pitch) + modelSize.y * sin(pitch)
        let aspect = bounds.height > 0 && bounds.width > 0 ? bounds.width / bounds.height : Tuning.usualAspect
        let extent = Swift.max(height, width / aspect) * Tuning.margin
        let distance = extent / 2 / tan(Tuning.fieldOfView / 2 * .pi / 180) + depth / 2
        pointOfView?.position = SCNVector3(0, 0, distance)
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
        for part in materials.values.joined() { part.show(nil) }
        if highlightsSelection, let selectedControlID {
            for part in materials[selectedControlID] ?? [] { part.show(.controlAccentColor) }
        }
        for part in pressedControlIDs.compactMap({ materials[$0] }).joined() { part.show(.systemGreen) }
    }

    private func turn(to newAngle: ControllerViewAngle, animated: Bool = true) {
        angle = newAngle
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? Tuning.turnDuration : 0
        tilt.eulerAngles.x = newAngle.pitch * .pi / 180
        turntable.eulerAngles.y = newAngle.yaw * .pi / 180
        SCNTransaction.commit()
    }

    /// Back to the pose the model was first shown in.
    func turnToRest() {
        turn(to: descriptor.restAngle, animated: animatesTurns)
    }

    // MARK: - Where inputs are

    /// Where an input shows in view coordinates once any turn has ended.
    /// Directions of a stick sit around its centre.
    func point(forInputID id: String) -> NSPoint? {
        guard let control = descriptor.control(forInputID: id),
              let nodes = controlNodes[control.id], !nodes.isEmpty else { return nil }
        let centres = nodes.map { node in
            let (low, high) = node.boundingBox
            return node.convertPosition(
                SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2), to: nil
            )
        }
        let count = CGFloat(centres.count)
        let centre = centres.reduce(SCNVector3Zero) {
            SCNVector3($0.x + $1.x / count, $0.y + $1.y / count, $0.z + $1.z / count)
        }
        let projected = projectPoint(centre)
        var point = NSPoint(x: projected.x, y: projected.y)
        guard control.kind != .button else { return point }
        switch id.split(separator: ".").last.flatMap({ ControlDirection(rawValue: String($0)) }) {
        case .up: point.y += Tuning.directionOffset
        case .down: point.y -= Tuning.directionOffset
        case .left: point.x -= Tuning.directionOffset
        case .right: point.x += Tuning.directionOffset
        case nil: break
        }
        return point
    }

    /// The input a click on the model means: one of the clicked control's,
    /// else the closest on the side facing the viewer. Nil beside the model.
    func inputID(at point: NSPoint, among inputIDs: [String]) -> String? {
        guard !hitTest(point, options: nil).isEmpty else { return nil }
        let clicked = controlID(at: point)
        let onControl = inputIDs.filter { descriptor.control(forInputID: $0)?.id == clicked }
        let candidates = onControl.isEmpty
            ? inputIDs.filter { id in
                descriptor.control(forInputID: id).map { $0.viewAngle == nil || $0.viewAngle == angle } == true
            }
            : onControl
        return candidates
            .compactMap { id in self.point(forInputID: id).map { (id, hypot($0.x - point.x, $0.y - point.y)) } }
            .min { $0.1 < $1.1 }?.0
    }

    // MARK: - Mouse

    /// Fired instead of `onSelect` for every click, on a control or not.
    var onClick: ((NSPoint) -> Void)?

    /// The control under a point in view coordinates.
    func controlID(at point: NSPoint) -> String? {
        var node = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first?.node
        while let current = node {
            if let match = descriptor.controls.first(where: { !$0.isMotion && controlNodes[$0.id]?.contains(current) == true }) {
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
        onTurn?()
    }

    override func mouseUp(with event: NSEvent) {
        guard !dragged else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let onClick {
            onClick(point)
        } else if let id = controlID(at: point) {
            onSelect?(id)
        }
    }
}
