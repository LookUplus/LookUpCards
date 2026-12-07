import AppKit
import Foundation

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let icon = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let assets = icon.appendingPathComponent("Assets", isDirectory: true)
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fill(_ ctx: CGContext, _ path: CGPath, _ hex: UInt32, alpha: CGFloat = 1) {
    ctx.addPath(path)
    ctx.setFillColor(color(hex, alpha: alpha))
    ctx.fillPath()
}

func cardBody(_ ctx: CGContext, rect: CGRect, colors: [UInt32], edge: UInt32) {
    let path = rounded(rect, radius: 56)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray,
                              locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.maxY),
                           end: CGPoint(x: rect.maxX, y: rect.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
    ctx.addPath(rounded(rect.insetBy(dx: 3, dy: 3), radius: 53))
    ctx.setLineWidth(6)
    ctx.setStrokeColor(color(edge, alpha: 0.46))
    ctx.strokePath()
}

func layer(_ filename: String, draw: (CGContext) -> Void) throws {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx)
    let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: assets.appendingPathComponent(filename))
}

try layer("Back Card.png") { ctx in
    ctx.translateBy(x: 489, y: 549)
    ctx.rotate(by: 0.18)
    cardBody(ctx, rect: CGRect(x: -256, y: -147, width: 512, height: 318),
             colors: [0x9DA6B8, 0x667389, 0x424D66], edge: 0xD9E1F3)
    fill(ctx, rounded(CGRect(x: -204, y: 85, width: 136, height: 18), radius: 9), 0xBCC8DE, alpha: 0.70)
}

try layer("Front Card.png") { ctx in
    let rect = CGRect(x: 264, y: 299, width: 536, height: 324)
    cardBody(ctx, rect: rect, colors: [0xFFC6A5, 0xF59468, 0xEB774C], edge: 0xFFF0DB)
    let ink: UInt32 = 0x332633
    fill(ctx, rounded(CGRect(x: 317, y: 485, width: 78, height: 59), radius: 13), ink, alpha: 0.84)
    fill(ctx, rounded(CGRect(x: 317, y: 376, width: 142, height: 20), radius: 10), ink, alpha: 0.87)
    fill(ctx, rounded(CGRect(x: 480, y: 376, width: 82, height: 20), radius: 10), ink, alpha: 0.62)
    ctx.setFillColor(color(0xFFF0DA, alpha: 0.90))
    ctx.fillEllipse(in: CGRect(x: 693, y: 492, width: 28, height: 28))
    ctx.setFillColor(color(0xFFF0DA, alpha: 0.69))
    ctx.fillEllipse(in: CGRect(x: 729, y: 492, width: 28, height: 28))
}

// The default gradient matches Meals & Training's app icon.
let manifest = """
{
  "fill-specializations": [
    {
      "value": {
        "linear-gradient": [
          "extended-srgb:0.34510,0.34902,0.40392,1.00000",
          "extended-srgb:0.17647,0.19216,0.25882,1.00000"
        ]
      }
    },
    { "appearance": "dark", "value": "system-dark" }
  ],
  "groups": [
    {
      "layers": [{ "image-name": "Front Card.png", "name": "主卡", "glass": false }],
      "shadow": { "kind": "neutral", "opacity": 0.45 },
      "specular": true
    },
    {
      "layers": [{ "image-name": "Back Card.png", "name": "背卡", "glass": false }],
      "shadow": { "kind": "neutral", "opacity": 0.32 },
      "specular": true
    }
  ],
  "supported-platforms": { "squares": ["macOS"] }
}
"""
try manifest.write(to: icon.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
