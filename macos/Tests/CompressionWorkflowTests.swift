import Foundation

@MainActor
private final class TestPicker: FilePicking {
    var selection: [URL] = []
    var destination: URL?
    var folder: URL?

    func chooseFiles() async -> [URL] { selection }
    func saveDestination(for source: CompressionFile) async -> URL? { destination }
    func chooseOutputFolder(in initialDirectory: URL?) async -> URL? { folder }
}

@main
@MainActor
struct CompressionWorkflowTests {
    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let engine = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let files = ["Résumé.pdf", "Photo.jpeg", "Logo.png"].map { directory.appendingPathComponent($0) }
        let scan = directory.appendingPathComponent("Scan.pdf")
        let originals = try files.map { try Data(contentsOf: $0) }
        let picker = TestPicker()
        let model = CompressionViewModel(picker: picker, compression: CompressionService(engineDirectory: engine))

        let sources = files.map { CompressionFile($0)! }
        let firstNames = sources.map { FileStorageService.suggestedCopyName(for: $0) }
        precondition(firstNames == ["Résumé_compressed.pdf", "Photo_compressed.jpeg", "Logo_compressed.png"])
        for file in files {
            precondition(FileSelectionService.canChoose(file))
            picker.selection = [file]
            model.chooseFiles()
            try await waitForIdle(model)
            precondition(model.canCompress && !model.isBatch && model.savedURLs.isEmpty)
            model.compress()
            try await waitForIdle(model)
            guard case .compressed(let contents, let bytes, let preview) = model.items[0].stage else {
                preconditionFailure("Expected compression for \(file.lastPathComponent)")
            }
            precondition(bytes >= CompressionFile.byteLimit && contents.data.count < CompressionFile.byteLimit)
            precondition((preview != nil) == (file.pathExtension != "pdf"))

            picker.destination = nil
            model.save()
            try await waitForIdle(model)
            precondition(model.savedURLs.isEmpty && model.items[0].hasUnsavedCopy)

            picker.destination = file
            model.save()
            try await waitForIdle(model)
            precondition(model.savedURLs.isEmpty && model.saveFeedback != nil)

            let copy = directory.appendingPathComponent("Saved \(file.lastPathComponent)")
            picker.destination = copy
            model.save()
            try await waitForIdle(model)
            let saved = try Data(contentsOf: copy)
            precondition(saved == contents.data && model.savedURLs == [copy])
            precondition(!FileSelectionService.canChoose(copy))
        }

        model.open(scan)
        try await waitForIdle(model)
        guard case .noText = model.items[0].stage else { preconditionFailure("Expected no selectable text") }
        precondition(model.savedURLs.isEmpty && !model.canSaveBatch)

        precondition(model.select(files + [scan]))
        try await waitForIdle(model)
        model.compress()
        model.cancel()
        try await waitForIdle(model)
        precondition(model.canCompress && !model.canSaveBatch)
        model.compress()
        try await waitForIdle(model)
        precondition(model.batchProgress.percent == 75 && model.batchProgress.failed == 1)
        for item in model.items.prefix(3) {
            guard case .compressed(_, _, nil) = item.stage else { preconditionFailure("Unexpected batch preview") }
        }
        model.chooseOutputFolder()
        try await waitForIdle(model)
        precondition(model.savedURLs.isEmpty && model.canSaveBatch)
        picker.folder = directory
        model.chooseOutputFolder()
        try await waitForIdle(model)
        precondition(model.savedURLs.count == 3 && !model.canSaveBatch)
        precondition(model.savedURLs.map(\.lastPathComponent) == firstNames)

        let nextNames = sources.map { FileStorageService.suggestedCopyName(for: $0) }
        let finder = try await FinderCompression.run(files + [scan], engine: engine) { _ in preconditionFailure() }
        precondition(finder.saved == 3 && finder.failures.count == 1)
        precondition(finder.failures[0].contains("Scan.pdf"))
        precondition(Set(finder.savedURLs.map(\.lastPathComponent)) == Set(nextNames))
        precondition(Set(finder.savedURLs.map(\.lastPathComponent)) == [
            "Résumé (2)_compressed.pdf", "Photo (2)_compressed.jpeg", "Logo (2)_compressed.png"
        ])
        for copy in model.savedURLs + finder.savedURLs {
            let data = try Data(contentsOf: copy)
            precondition(!data.isEmpty && data.count < CompressionFile.byteLimit)
        }
        let after = try files.map { try Data(contentsOf: $0) }
        precondition(originals == after)
        print("App and Finder PDF, JPEG, PNG, previews, cancel, retry, partial success and saving passed.")
    }

    private static func waitForIdle(_ model: CompressionViewModel) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while model.isBusy {
            precondition(ContinuousClock.now < deadline, "Operation timed out")
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
