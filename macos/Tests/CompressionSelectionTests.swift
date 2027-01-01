import Foundation

@main
@MainActor
struct CompressionSelectionTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let small = directory.appendingPathComponent("Small.pdf")
        let secondSmall = directory.appendingPathComponent("Small.png")
        let atTarget = directory.appendingPathComponent("At target.jpg")
        let tooLarge = directory.appendingPathComponent("Too large.pdf")
        try Data([0]).write(to: small)
        try Data([0]).write(to: secondSmall)
        try Data(count: CompressionFile.byteLimit).write(to: atTarget)
        try Data(count: CompressionFile.Format.pdf.inputByteLimit + 1).write(to: tooLarge)

        let model = CompressionViewModel()
        precondition(model.select([small]))
        try await waitUntil { !model.isSelecting }
        precondition(model.items.isEmpty && !model.canCompress && !model.hasStartedCompression)
        guard case .allUnderLimit(1) = model.selectionAlert else { preconditionFailure("Expected a size alert") }
        precondition(model.selectionAlert?.title == "Your selected file is already under 1 MB.")
        precondition(model.selectionFeedback == nil)
        model.discardSelection()
        precondition(model.items.isEmpty && model.selectionAlert == nil && !model.isBusy)

        precondition(model.select([small, secondSmall]))
        try await waitUntil { !model.isSelecting }
        precondition(model.items.isEmpty && !model.isBatch)
        guard case .allUnderLimit(2) = model.selectionAlert else { preconditionFailure("Expected a size alert") }
        precondition(model.selectionAlert?.title == "2 selected files are already under 1 MB.")
        precondition(model.selectionFeedback == nil && !model.hasStartedCompression)
        model.discardSelection()
        precondition(model.underLimitCount == 0 && !model.isBusy)

        precondition(model.select([small, tooLarge]))
        try await waitUntil { !model.isSelecting }
        precondition(model.isBatch && model.batchProgress.failed == 1 && !model.hasStartedCompression)

        let mixed = [small, secondSmall, atTarget, small]
        precondition(model.select(mixed))
        try await waitUntil { !model.isSelecting }
        precondition(model.canCompress && model.isBatch && model.selectionAlert == nil)
        precondition(model.underLimitCount == 2 && model.items.map(\.file.url) == [atTarget])
        precondition(!model.hasStartedCompression && !model.isWorking)

        model.compress()
        guard case .skipUnderLimit(2) = model.selectionAlert else { preconditionFailure("Expected confirmation") }
        precondition(!model.hasStartedCompression && !model.isWorking && model.isBusy)
        model.discardSelection()
        precondition(model.items.isEmpty && !model.isBatch && !model.isBusy)
        precondition(model.underLimitCount == 0 && model.selectionFeedback == nil && model.saveFeedback == nil)

        precondition(model.select([atTarget, small]))
        try await waitUntil { !model.isSelecting }
        model.compress()
        guard case .skipUnderLimit(1) = model.selectionAlert else { preconditionFailure("Expected confirmation") }
        model.compressRemainingFiles()
        precondition(model.selectionAlert == nil && model.hasStartedCompression && model.isWorking)
        try await waitUntil { !model.isWorking }
        // The file at the size boundary is attempted. Its synthetic bytes are not a JPEG.
        precondition(model.batchProgress.total == 1 && model.batchProgress.failed == 1)
        precondition(model.items.first?.file.url == atTarget)

        precondition(model.select([atTarget]))
        try await waitUntil { !model.isSelecting }
        precondition(!model.hasStartedCompression && model.underLimitCount == 0)
        model.compress()
        precondition(model.selectionAlert == nil && model.hasStartedCompression)
        try await waitUntil { !model.isWorking }

        let folder = directory.appendingPathComponent("Batch", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let limit = CompressionBatch.maximumFileCount
        for index in 0..<limit {
            try FileManager.default.linkItem(at: small, to: folder.appendingPathComponent("\(index).pdf"))
        }
        precondition(model.select([folder]))
        try await waitUntil { !model.isSelecting }
        guard case .allUnderLimit(let count) = model.selectionAlert, count == limit else {
            preconditionFailure("Expected all 50 files to fit within the selection limit")
        }
        model.discardSelection()

        precondition(model.select([folder, atTarget]))
        try await waitUntil { !model.isSelecting }
        guard case .tooManyFiles = model.selectionAlert else { preconditionFailure("Expected the batch limit alert") }
        model.discardSelection()
        precondition(model.items.isEmpty && !model.hasStartedCompression && !model.isBusy)

        precondition(model.select([folder, secondSmall]))
        try await waitUntil { !model.isSelecting }
        guard case .tooManyFiles = model.selectionAlert else { preconditionFailure("Expected the batch limit alert") }
        model.discardSelection()
        print("Under-limit alerts, mixed-selection confirmation, reset, progress, and batch limits passed.")
    }

    private static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        preconditionFailure("Timed out waiting for the operation")
    }
}
