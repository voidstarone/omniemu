// Makes the TV app's icons from the artwork, unchanged. Usage: swift make-icons.swift <artwork.png> <folder> [preview.png]
//
// The TV's Home draws an icon at 115/126 of its tile and fills the rest with `iconColor`. So the outermost part of the
// artwork, which is only the cabinet's face, is left to that colour, and the rest is as large as if it filled the tile.
import AppKit

let tile = 126.0, icon = 115.0
let face: [Double] = [226, 216, 185] // iconColor in build.sh: #e2d8b9
let arguments = CommandLine.arguments
let art = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: arguments[1])))!.cgImage!
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func canvas(_ size: Int) -> CGContext {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    return c
}
func write(_ image: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let margin = (1 - icon / tile) / 2, width = Double(art.width), height = Double(art.height)
let inner = art.cropping(to: CGRect(x: width * margin, y: height * margin, width: width * icon / tile, height: height * icon / tile).integral)!
for size in [80, 160, 640] {
    let c = canvas(size)
    c.draw(inner, in: CGRect(x: 0, y: 0, width: size, height: size))
    write(c.makeImage()!, "\(arguments[2])/icon\(size).png")
}
if arguments.count > 3 { // as Home shows it
    let size = 692, c = canvas(size), shown = Double(size) * icon / tile
    c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: size, height: size), cornerWidth: 55, cornerHeight: 55, transform: nil))
    c.setFillColor(CGColor(colorSpace: space, components: face.map { $0 / 255 } + [1])!)
    c.fillPath()
    let at = (Double(size) - shown) / 2
    c.draw(inner, in: CGRect(x: at, y: at, width: shown, height: shown))
    write(c.makeImage()!, arguments[3])
}
