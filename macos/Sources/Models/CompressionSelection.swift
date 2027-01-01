import Foundation

struct CompressionSelection: Sendable {
    var files: [(file: CompressionFile, size: Int?)] = []
    var isBatch: Bool
    var underLimitCount = 0
    var unsupportedCount = 0
    var unreadableFolders = 0

    var exceedsFileLimit: Bool { files.count + underLimitCount > CompressionBatch.maximumFileCount }
}
