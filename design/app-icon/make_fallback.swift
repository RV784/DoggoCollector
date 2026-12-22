// Flattens the layers into the opaque, square 1024 fallback. No rounded
// corners and no alpha: the App Store and older iOS versions add the mask.
// Usage: swift make_fallback.swift <icon folder> <output.png>
import AppKit
import CoreImage

let side = 1024, seam: CGFloat = 752, S = CGFloat(side)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func context() -> CGContext {
    CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func draw(_ name: String, in c: CGContext) {
    guard let image = NSImage(contentsOfFile: "\(CommandLine.arguments[1])/Assets/\(name).svg") else { fatalError("missing \(name).svg") }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    image.draw(in: NSRect(x: 0, y: 0, width: S, height: S))
}
func gradient(_ a: CGColor, _ b: CGColor, from: CGFloat, to: CGFloat, in c: CGContext) {
    c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [a, b] as CFArray, locations: nil)!,
                         start: CGPoint(x: 0, y: from), end: CGPoint(x: 0, y: to), options: [])
}

let c = context()
gradient(color(0xFAB83D), color(0xF5A623), from: S, to: 0, in: c)
// Soft shadows stand in for the ones Liquid Glass adds between these layers.
// The layer order comes from icon.json, which lists front to back.
struct Icon: Decodable {
    struct Layer: Decodable {
        let file: String, glass: Bool?
        enum CodingKeys: String, CodingKey { case file = "image-name", glass }
    }
    struct Group: Decodable { let layers: [Layer] }
    let groups: [Group]
}
let icon = try! JSONDecoder().decode(Icon.self, from: Data(contentsOf: URL(fileURLWithPath: "\(CommandLine.arguments[1])/icon.json")))
// Groups 0 and 1 are the caption and the glass strip, drawn separately below.
for (index, group) in icon.groups.enumerated().dropFirst(2).reversed() {
  for layer in group.layers.reversed() {
    let name = layer.file.replacingOccurrences(of: ".svg", with: "")
    c.saveGState()
    if index == 2, layer.glass != false { c.setShadow(offset: CGSize(width: 0, height: -10), blur: 34, color: color(0x2B2013, 0.32)) }
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    draw(name, in: c)
    c.endTransparencyLayer()
    c.restoreGState()
  }
}

// The glass strip: everything below the seam blurred, then lightened.
let strip = CGRect(x: 0, y: 0, width: S, height: S - seam)
let scene = CIImage(cgImage: c.makeImage()!)
let blurred = scene.clampedToExtent().applyingGaussianBlur(sigma: 34).cropped(to: scene.extent)
c.saveGState()
c.clip(to: strip)
c.draw(CIContext().createCGImage(blurred, from: scene.extent)!, in: CGRect(x: 0, y: 0, width: S, height: S))
gradient(color(0xFFFFFF, 0.8), color(0xFFFFFF, 0.3), from: S - seam, to: 0, in: c)
c.restoreGState()
draw("caption", in: c)

let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
