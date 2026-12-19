import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImagePDFWriter {
    struct Profile {
        let dpi: CGFloat
        let quality: Double
    }

    static let profiles: [Profile] = [
        Profile(dpi: 144, quality: 0.82),
        Profile(dpi: 120, quality: 0.70),
        Profile(dpi: 96, quality: 0.60),
        Profile(dpi: 80, quality: 0.50),
        Profile(dpi: 68, quality: 0.40),
        Profile(dpi: 56, quality: 0.30),
    ]

    static func render(_ document: CGPDFDocument, profile: Profile) throws -> Data {
        let result = NSMutableData()
        guard let consumer = CGDataConsumer(data: result),
              let output = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw PDFCompressionError.renderFailed
        }
        for index in 1...document.numberOfPages {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw PDFCompressionError.renderFailed }
                let crop = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
                guard !crop.isEmpty, crop.width.isFinite, crop.height.isFinite else {
                    throw PDFCompressionError.renderFailed
                }
                let isSideways = page.rotationAngle % 180 != 0
                var bounds = CGRect(
                    x: 0, y: 0,
                    width: isSideways ? crop.height : crop.width,
                    height: isSideways ? crop.width : crop.height
                )
                let jpeg = try makeJPEG(from: page, bounds: bounds, profile: profile)
                let mediaBox = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
                output.beginPDFPage([kCGPDFContextMediaBox: mediaBox] as CFDictionary)
                output.draw(jpeg, in: bounds)
                output.endPDFPage()
            }
        }
        output.closePDF()
        return result as Data
    }

    private static func makeJPEG(from page: CGPDFPage, bounds: CGRect, profile: Profile) throws -> CGImage {
        let maxSide = max(bounds.width, bounds.height)
        let scale = min(profile.dpi / 72, 2_200 / maxSide)
        let width = max(1, Int((bounds.width * scale).rounded()))
        let height = max(1, Int((bounds.height * scale).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { throw PDFCompressionError.renderFailed }

        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
        bitmap.fill(canvas)
        bitmap.scaleBy(x: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height)
        bitmap.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
        bitmap.clip(to: page.getBoxRect(.cropBox))
        bitmap.drawPDFPage(page)

        let encoded = NSMutableData()
        guard let image = bitmap.makeImage(),
              let destination = CGImageDestinationCreateWithData(
                encoded, UTType.jpeg.identifier as CFString, 1, nil
              ) else { throw PDFCompressionError.renderFailed }
        let options = [kCGImageDestinationLossyCompressionQuality: profile.quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithData(encoded, nil),
              let jpeg = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PDFCompressionError.renderFailed
        }
        return jpeg
    }
}
