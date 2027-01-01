import Foundation

struct CompressionItem: Sendable {
    let file: CompressionFile
    let size: Int?
    var stage: CompressionStage
    var savedURL: URL?

    var hasUnsavedCopy: Bool { savedURL == nil && stage.contents != nil }

    init(file: CompressionFile, size: Int?) {
        self.file = file
        self.size = size
        stage = (size ?? 0) > file.format.inputByteLimit ? .inputTooLarge(file.format) : .ready
    }
}
