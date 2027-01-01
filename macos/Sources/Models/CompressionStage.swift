import CoreGraphics

enum CompressionStage: Sendable {
    case ready
    case working
    case alreadySmall(Int)
    case noText
    case compressed(FileContents, originalBytes: Int, imagePreview: CGImage? = nil)
    case aboveLimit(Int)
    case inputTooLarge(CompressionFile.Format)
    case failed(title: String, detail: String)

    init(_ outcome: CompressionOutcome, showsImagePreview: Bool) {
        switch outcome {
        case .alreadyBelowLimit(let contents): self = .alreadySmall(contents.data.count)
        case .noText: self = .noText
        case .aboveLimit(let bytes): self = .aboveLimit(bytes)
        case .compressed(let contents, let bytes, let preview):
            self = .compressed(contents, originalBytes: bytes, imagePreview: showsImagePreview ? preview : nil)
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var contents: FileContents? {
        if case .compressed(let contents, _, _) = self { return contents }
        return nil
    }
}
