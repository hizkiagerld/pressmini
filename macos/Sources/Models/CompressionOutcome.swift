import CoreGraphics

enum CompressionOutcome: Sendable {
    case alreadyBelowLimit(FileContents)
    case compressed(FileContents, originalBytes: Int, preview: CGImage?)
    case noText
    case aboveLimit(smallestBytes: Int)
}
