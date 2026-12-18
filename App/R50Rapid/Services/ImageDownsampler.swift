import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum ImageDownsampler {
    static func thumbnailJPEG(from data: Data, maxPixel: Int = 240) -> Data? {
        downsample(data, maxPixel: maxPixel, quality: 0.72)
    }

    static func previewJPEG(from data: Data, maxPixel: Int = 1600) -> Data? {
        downsample(data, maxPixel: maxPixel, quality: 0.86)
    }

    static func image(from data: Data) -> UIImage? {
        UIImage(data: data)
    }

    private static func downsample(_ data: Data, maxPixel: Int, quality: CGFloat) -> Data? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return data
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return data
        }
        let output = NSMutableData()
        let type = UTType.jpeg.identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else {
            return data
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return data }
        return output as Data
    }
}
