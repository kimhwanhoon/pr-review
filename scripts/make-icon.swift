// Draws AppIcon.iconset: a page of code with one line underlined in blue pencil.
// Usage: swift make-icon.swift <out.iconset>
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func draw(_ px: Int) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.28))
    c.addPath(tile); c.setFillColor(color(0xF6F8FC)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()

    // code lines: (y, x, width, colour)
    let ink: UInt32 = 0xC3CCDC
    for (y, x, w, hex) in [(770.0, 210.0, 150.0, 0x9FB4E6), (770, 384, 250, ink), (674, 270, 330, ink), (578, 270, 120, 0x9FB4E6), (578, 414, 306, 0x6F7F9C),
                           (420, 270, 210, ink), (324, 210, 110, ink)] as [(Double, Double, Double, UInt32)] {
        c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: 40), cornerWidth: 20, cornerHeight: 20, transform: nil))
        c.setFillColor(color(hex)); c.fillPath()
    }

    // the pencil stroke under the third line, ending at the pencil's tip
    let stroke = CGMutablePath()
    stroke.move(to: CGPoint(x: 262, y: 530))
    stroke.addCurve(to: CGPoint(x: 566, y: 528), control1: CGPoint(x: 350, y: 552), control2: CGPoint(x: 440, y: 508))
    c.addPath(stroke); c.setStrokeColor(color(0x2B59C3)); c.setLineWidth(26); c.setLineCap(.round); c.strokePath()

    // the pencil, drawn pointing left along +x and turned into place
    c.translateBy(x: 560, y: 524); c.rotate(by: -.pi / 4.1)
    c.setShadow(offset: CGSize(width: 0, height: -14), blur: 26, color: color(0x10204A, 0.35))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    func shape(_ points: [(Double, Double)], _ hex: UInt32) {
        c.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) }); c.closePath(); c.setFillColor(color(hex)); c.fillPath()
    }
    shape([(0, 0), (150, 66), (180, 66), (180, -66), (150, -66)], 0xF0D2A4)
    shape([(0, 0), (54, 24), (54, -24)], 0x1D3F94)
    shape([(150, 66), (174, 44), (150, 22), (900, 22), (900, 66)], 0x5C86EA)
    shape([(150, 22), (178, 0), (150, -22), (900, -22), (900, 22)], 0x2B59C3)
    shape([(150, -22), (174, -44), (150, -66), (900, -66), (900, -22)], 0x1D3F94)
    c.endTransparencyLayer()

    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appending(path: "icon_\(size)x\(size)@2x.png"))
}
