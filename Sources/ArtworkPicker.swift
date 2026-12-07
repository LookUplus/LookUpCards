import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct ArtworkPicker: View {
    @Binding var artwork: Data?
    let label: String
    let maxDimension: Int
    @State private var choosing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let artwork, let image = NSImage(data: artwork) {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 58, height: 37)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
                }
                Button(artwork == nil ? "选择\(label)…" : "更换\(label)…", systemImage: "photo") { choosing = true }
                if artwork != nil {
                    Button("移除\(label)", role: .destructive) { artwork = nil; error = nil }
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(Art.warmInk) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { result in
            do {
                artwork = try ArtworkImage.png(ArtworkImage.read(try result.get(), maxDimension: maxDimension))
                error = nil
            } catch {
                self.error = "无法读取图片。请选择可打开的 PNG、JPEG 或其他常见图像。"
            }
        }
    }

}

enum ArtworkImage {
    static func read(_ url: URL, maxDimension: Int) throws -> CGImage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try thumbnail(CGImageSourceCreateWithURL(url as CFURL, nil), maxDimension: maxDimension)
    }

    static func read(_ data: Data, maxDimension: Int) throws -> CGImage {
        try thumbnail(CGImageSourceCreateWithData(data as CFData, nil), maxDimension: maxDimension)
    }

    private static func thumbnail(_ source: CGImageSource?, maxDimension: Int) throws -> CGImage {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: maxDimension] as CFDictionary
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }

    static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
