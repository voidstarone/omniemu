// Draws the consoles' icons for the library's console list from the app's own
// controller models, and DOS's from a mouse.
//
// Usage: swift Scripts/console-icons/render.swift <Resources folder> [console...]
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SceneKit

/// Consoles whose controller model goes by another name.
let borrowed = ["ps4": "ds4", "xbox360": "xbox", "pcenginecd": "pce", "neogeo": "arcade"]
let consoles = [
    "arcade", "a2600", "dos", "a5200", "nes", "sg1000", "sms", "a7800", "pce", "genesis", "pcenginecd", "gb", "lynx",
    "neogeo", "gamegear", "snes", "segacd", "saturn", "psx", "n64", "gbc", "ngp", "dreamcast", "ngpc", "ps2", "gba",
    "gamecube", "xbox", "nds", "psp", "xbox360", "ps3", "wii", "wiiu", "ps4",
]
/// A picture of something other than the controller seen from the front.
struct Portrait {
    let model: URL
    /// Radians: turned on the desk first, then tilted toward the viewer.
    let turn, tilt: Double
    /// How much of the model's size the picture spans.
    let span: Double
}
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let portraits = [
    "dos": Portrait(model: here.appendingPathComponent("pc_mouse.usdz"), turn: 2.55, tilt: -0.85, span: 0.94),
]
let side = 256
let resources = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
guard let device = MTLCreateSystemDefaultDevice() else { fatalError("no Metal device") }

/// A light rim, without which black controllers vanish on a dark sidebar.
func outlined(_ image: CIImage) -> CIImage {
    let grown = CIFilter.morphologyMaximum()
    grown.inputImage = image
    grown.radius = 4
    let rim = CIFilter.colorMatrix()
    rim.inputImage = grown.outputImage
    let light = CIVector(x: 0, y: 0, z: 0, w: 0.72)
    rim.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
    rim.rVector = light
    rim.gVector = light
    rim.bVector = light
    return image.composited(over: rim.outputImage!)
}

let context = CIContext()
let wanted = CommandLine.arguments.dropFirst(2)
for console in consoles where wanted.isEmpty || wanted.contains(console) {
    let portrait = portraits[console]
    let model = portrait?.model ?? resources.appendingPathComponent("pad_\(borrowed[console] ?? console).usdz")
    let loaded = try SCNScene(url: model)
    let scene = SCNScene()
    let content = SCNNode()
    loaded.rootNode.childNodes.forEach(content.addChildNode)
    let (low, high) = content.boundingBox
    content.position = SCNVector3(-(low.x + high.x) / 2, -(low.y + high.y) / 2, -(low.z + high.z) / 2)
    let tilt = SCNNode()
    let turn = SCNNode()
    turn.eulerAngles.z = portrait?.turn ?? 0
    turn.addChildNode(content)
    tilt.addChildNode(turn)
    tilt.eulerAngles.x = portrait?.tilt ?? 0.2
    scene.rootNode.addChildNode(tilt)

    let camera = SCNNode()
    camera.camera = SCNCamera()
    camera.camera?.fieldOfView = 20
    camera.camera?.automaticallyAdjustsZRange = true
    let extent = max(high.x - low.x, high.y - low.y) * (portrait?.span ?? 1.1)
    camera.position.z = extent / 2 / tan(10 * .pi / 180) + (high.z - low.z) / 2
    scene.rootNode.addChildNode(camera)
    scene.background.contents = NSColor.clear

    let renderer = SCNRenderer(device: device)
    renderer.scene = scene
    renderer.pointOfView = camera
    renderer.autoenablesDefaultLighting = true
    let image = renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    let frame = CGRect(x: 0, y: 0, width: side, height: side)
    guard let drawn = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let picture = context.createCGImage(outlined(CIImage(cgImage: drawn)), from: frame),
          let png = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) else {
        fatalError("cannot draw \(console)")
    }
    try png.write(to: resources.appendingPathComponent("console_\(console).png"))
}
