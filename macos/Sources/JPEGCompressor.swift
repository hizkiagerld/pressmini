import Foundation
import ImageIO
import UniformTypeIdentifiers

struct CompressedJPEG: Sendable {
    let contents: CompressionFile.Contents
    let originalBytes: Int
    let originalWidth: Int
    let originalHeight: Int
    let quality: Double
    let preview: CGImage
}

enum JPEGCompressionOutcome: Sendable {
    case alreadyBelowLimit(CompressionFile.Contents)
    case compressed(CompressedJPEG)
    case aboveLimit(smallestBytes: Int)
}

private enum JPEGCompressionError: LocalizedError {
    case dimensionsTooLarge
    case invalidJPEG
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .dimensionsTooLarge:
            "Choose a JPEG no larger than 48 megapixels."
        case .invalidJPEG:
            "The input could not be decoded as a complete JPEG."
        case .encodingFailed:
            "The output could not be verified as a readable JPEG."
        }
    }
}

private func encode(_ image: CGImage, quality: Double) throws -> Data {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data, UTType.jpeg.identifier as CFString, 1, nil
    ) else { throw JPEGCompressionError.encodingFailed }
    let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
    CGImageDestinationAddImage(destination, image, options)
    guard CGImageDestinationFinalize(destination) else { throw JPEGCompressionError.encodingFailed }
    return data as Data
}

private func hasJPEGEndMarker(_ data: Data) -> Bool {
    guard data.starts(with: [0xff, 0xd8]) else { return false }
    var offset = 2
    // Skip header segments so an embedded EXIF thumbnail cannot satisfy the check.
    while offset + 3 < data.count, data[offset] == 0xff {
        offset += 1
        if data[offset] == 0xff { continue }
        let marker = data[offset]
        offset += 1
        let length = Int(data[offset]) * 256 + Int(data[offset + 1])
        guard length >= 2, length <= data.count - offset else { return false }
        offset += length
        if marker == 0xda {
            return data.range(of: Data([0xff, 0xd9]), in: offset..<data.count) != nil
        }
    }
    return false
}

enum JPEGCompressor {
    private static let inputPixelLimit = 48_000_000
    private static let qualities = [0.95, 0.90, 0.84, 0.78, 0.72]

    static func compress(_ input: URL) throws -> JPEGCompressionOutcome {
        try Task.checkCancellation()
        let inputContents = try CompressionFile.readInput(input, as: .jpeg)
        let original = inputContents.data
        guard hasJPEGEndMarker(original),
              let source = CGImageSourceCreateWithData(original as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else {
            throw JPEGCompressionError.invalidJPEG
        }
        guard width <= inputPixelLimit / height else { throw JPEGCompressionError.dimensionsTooLarge }

        var edge = min(max(width, height), 5_000)
        let minimumEdge = min(edge, 1_600)
        var smallestBytes = Int.max

        while true {
            try Task.checkCancellation()
            // Apply EXIF orientation to the pixels. Build every size from the original.
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: edge,
            ] as CFDictionary
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
                  CGImageSourceGetStatus(source) == .statusComplete,
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                throw JPEGCompressionError.invalidJPEG
            }
            try Task.checkCancellation()
            if original.count < CompressionFile.byteLimit {
                return .alreadyBelowLimit(inputContents)
            }

            for quality in qualities {
                try Task.checkCancellation()
                let data = try encode(image, quality: quality)
                smallestBytes = min(smallestBytes, data.count)
                guard data.count < CompressionFile.byteLimit else { continue }

                guard let result = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetType(result) as String? == UTType.jpeg.identifier,
                      let decoded = CGImageSourceCreateImageAtIndex(
                        result, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                      ),
                      CGImageSourceGetStatusAtIndex(result, 0) == .statusComplete,
                      decoded.width == image.width, decoded.height == image.height else {
                    throw JPEGCompressionError.encodingFailed
                }
                try Task.checkCancellation()
                return .compressed(CompressedJPEG(
                    contents: inputContents.replacingData(with: data), originalBytes: original.count, originalWidth: width,
                    originalHeight: height, quality: quality, preview: decoded
                ))
            }
            guard edge > minimumEdge else { return .aboveLimit(smallestBytes: smallestBytes) }
            edge = max(minimumEdge, Int(Double(edge) * 0.85))
        }
    }
}
