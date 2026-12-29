import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PNGCompressionOutcome: Sendable {
    case alreadyBelowLimit(CompressionFile.Contents)
    case compressed(CompressionFile.Contents, originalBytes: Int, preview: CGImage)
    case aboveLimit(smallestBytes: Int)
}

enum PNGCompressor {
    private struct Reply: Decodable {
        enum Status: String, Decodable {
            case alreadySmall, compressed, aboveLimit, animated, tooManyPixels, invalid
        }

        let status: Status
        let bytes: Int?
    }

    static func compress(
        _ url: URL, engineDirectory: URL? = CompressionEngine.bundledDirectory
    ) async throws -> PNGCompressionOutcome {
        try Task.checkCancellation()
        let input = try CompressionFile.readInput(url, as: .png)
        let reply: Reply
        let output: Data?
        do {
            (reply, output) = try await CompressionEngine.run(
                script: "compress_png.py", input: input.data, fileExtension: "png", directory: engineDirectory,
                arguments: [String(CompressionFile.byteLimit)]
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw PNGError.engineFailed
        }

        switch reply.status {
        case .animated: throw PNGError.animated
        case .tooManyPixels: throw PNGError.tooManyPixels
        case .invalid: throw PNGError.invalid
        case .aboveLimit:
            guard let bytes = reply.bytes else { throw PNGError.engineFailed }
            return .aboveLimit(smallestBytes: bytes)
        case .alreadySmall:
            guard input.data.count < CompressionFile.byteLimit else { throw PNGError.verificationFailed }
            return .alreadyBelowLimit(input)
        case .compressed:
            guard let data = output, data.count < CompressionFile.byteLimit, data.count == reply.bytes,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetType(source) as String? == UTType.png.identifier,
                  CGImageSourceGetCount(source) == 1,
                  let preview = CGImageSourceCreateImageAtIndex(
                      source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                  ),
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
                throw PNGError.verificationFailed
            }
            try Task.checkCancellation()
            return .compressed(input.replacingData(with: data), originalBytes: input.data.count, preview: preview)
        }
    }

    private enum PNGError: LocalizedError {
        case animated
        case tooManyPixels
        case invalid
        case engineFailed
        case verificationFailed

        var errorDescription: String? {
            switch self {
            case .animated: "Choose a static PNG. Animated PNG files are unsupported."
            case .tooManyPixels: "Choose a PNG no larger than 24 megapixels."
            case .invalid: "The input could not be decoded as a complete PNG."
            case .engineFailed: "The local PNG compression engine did not finish successfully."
            case .verificationFailed: "The output could not be verified as a readable PNG."
            }
        }
    }
}
