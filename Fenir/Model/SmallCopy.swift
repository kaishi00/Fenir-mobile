import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension SmallCopy {
    /// Nil for what isn't a picture, and for one that can't be read. Never opens all of a large photo at once.
    static func of(_ file: URL) -> SmallCopy? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let type = CGImageSourceGetType(source) as String?, UTType(type)?.conforms(to: .image) == true else { return nil }
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, how as CFDictionary),
              let paper = CGContext(data: nil, width: small.width, height: small.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // A JPEG has nothing to see through. Drawn anew, it also says nothing of where it was taken.
        let all = CGRect(x: 0, y: 0, width: small.width, height: small.height)
        paper.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        paper.fill(all)
        paper.draw(small, in: all)
        guard let drawn = paper.makeImage() else { return nil }
        for quality in [0.85, 0.7, 0.5] {
            let data = NSMutableData()
            guard let to = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(to, drawn, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(to), data.length <= largest { return SmallCopy(data: data as Data, wide: small.width, high: small.height) }
        }
        return nil
    }
}
