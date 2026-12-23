import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Only the built-in catalog is eligible. Never read a user-provided image, a receipt,
/// an arbitrary URL, or a Keychain item. Re-encode pixels without source metadata.
@MainActor
enum NASCardPreviews {
    private static var thumbnails: [Int: Data] = [:]

    static func images(for cards: [Card]) -> [String: Data] {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("CardFaces") else { return [:] }
        var result: [String: Data] = [:]
        var bytes = 0
        for card in cards where card.customArtwork == nil {
            guard let artwork = CardArtwork.matching(card), !artwork.file.isEmpty,
                  (artwork.file as NSString).lastPathComponent == artwork.file,
                  !artwork.file.hasPrefix(".") else { continue }
            if thumbnails[artwork.id] == nil {
                let url = folder.appendingPathComponent(artwork.file)
                guard let image = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
                thumbnails[artwork.id] = encodedThumbnail(image)
            }
            guard let data = thumbnails[artwork.id] else { continue }
            bytes += data.count
            // Leave room for Base64, object IDs and the request envelope.
            guard bytes <= 5 * 1024 * 1024 else { return [:] }
            result[card.id.uuidString] = data
        }
        return result
    }

    static func encodedThumbnail(_ source: CGImageSource) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 540
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        for quality in [0.83, 0.65, 0.5] {
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
                return nil
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), output.length <= 128 * 1024 { return output as Data }
        }
        return nil
    }
}
