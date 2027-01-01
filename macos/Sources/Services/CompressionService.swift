import Foundation

struct CompressionService: Sendable {
    private let engineDirectory: URL?

    init(engineDirectory: URL? = CompressionEngine.bundledDirectory) {
        self.engineDirectory = engineDirectory
    }

    // The app and Finder share validation and compression, but decide separately
    // whether to offer a preview, save automatically, or skip a small file.
    func compress(_ file: CompressionFile) async throws -> CompressionOutcome {
        try Task.checkCancellation()
        switch file.format {
        case .pdf:
            switch try await PDFCompressor.compress(file.url, engineDirectory: engineDirectory) {
            case .alreadyBelowLimit(let contents): return .alreadyBelowLimit(contents)
            case .compressed(let pdf): return .compressed(pdf.contents, originalBytes: pdf.originalBytes, preview: nil)
            case .noText: return .noText
            case .aboveLimit(let bytes): return .aboveLimit(smallestBytes: bytes)
            }
        case .jpeg:
            switch try JPEGCompressor.compress(file.url) {
            case .alreadyBelowLimit(let contents): return .alreadyBelowLimit(contents)
            case .compressed(let jpeg): return .compressed(jpeg.contents, originalBytes: jpeg.originalBytes, preview: jpeg.preview)
            case .aboveLimit(let bytes): return .aboveLimit(smallestBytes: bytes)
            }
        case .png:
            switch try await PNGCompressor.compress(file.url, engineDirectory: engineDirectory) {
            case .alreadyBelowLimit(let contents): return .alreadyBelowLimit(contents)
            case .compressed(let contents, let bytes, let preview):
                return .compressed(contents, originalBytes: bytes, preview: preview)
            case .aboveLimit(let bytes): return .aboveLimit(smallestBytes: bytes)
            }
        }
    }
}
