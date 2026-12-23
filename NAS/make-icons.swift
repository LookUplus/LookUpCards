// From NAS/, run swift ../Tools/MakeIcon.swift /path/to/App.icon,
// then swift make-icons.swift /path/to/App.icon. The Mac layers stay unchanged.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Assets")
let layers = try ["Back Card.png", "Front Card.png"].map {
    try NSBitmapImageRep(data: Data(contentsOf: root.appendingPathComponent($0)))!.cgImage!
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func canvas(_ size: Int) -> CGContext {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    return context
}

// The fnOS launcher does not apply the system icon mask. Use continuous corners
// on its tile, but leave the touch icon square for the mobile OS to mask.
func tile() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 512, y: 0))
    for quadrant in 0..<4 {
        let transform = CGAffineTransform(translationX: 512, y: 512)
            .rotated(by: CGFloat(quadrant) * .pi / 2)
        path.addLine(to: CGPoint(x: 191, y: -512), transform: transform)
        path.addCurve(to: CGPoint(x: 512, y: -191),
                      control1: CGPoint(x: 424, y: -512), control2: CGPoint(x: 512, y: -424),
                      transform: transform)
    }
    path.closeSubpath()
    return path
}

func render(launcher: Bool) -> CGImage {
    let ctx = canvas(1024)
    let mask = tile()
    if launcher {
        ctx.addPath(mask)
        ctx.clip()
    }
    let gradient = CGGradient(colorSpace: space,
        colorComponents: [0.345,0.349,0.404,1, 0.176,0.192,0.259,1], locations: nil, count: 2)!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
    if launcher {
        for (width, opacity): (CGFloat, CGFloat) in [(39,0.035), (21,0.08), (9,0.16)] {
            ctx.addPath(mask)
            ctx.setLineWidth(width)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: opacity))
            ctx.strokePath()
        }
    }
    // Center the optical bounds of the stack, including the tilted rear card.
    ctx.setShadow(offset: CGSize(width: 0, height: -13), blur: 33, color: CGColor(gray: 0, alpha: 0.38))
    for layer in layers { ctx.draw(layer, in: CGRect(x: -124, y: -139, width: 1280, height: 1280)) }
    return ctx.makeImage()!
}

let launcher = render(launcher: true)
for (size, files) in [
    (64, ["ICON.PNG", "app/ui/images/icon_64.png"]),
    (256, ["ICON_256.PNG", "app/ui/images/icon_256.png"]),
    (512, ["app/www/icon.png"])
] {
    let ctx = canvas(size)
    ctx.draw(size == 512 ? render(launcher: false) : launcher, in: CGRect(x: 0, y: 0, width: size, height: size))
    let image = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    if size != 512 {
        precondition(image.colorAt(x: 0, y: 0)!.alphaComponent < 0.01)
        precondition(image.colorAt(x: 0, y: size / 2)!.alphaComponent > 0.98)
    }
    let png = image.representation(using: .png, properties: [:])!
    for file in files { try png.write(to: URL(fileURLWithPath: "package/" + file)) }
}
