import AppKit

@main
@MainActor
final class FinderWorker: NSObject, NSApplicationDelegate {
    static func main() {
        let application = NSApplication.shared
        let worker = FinderWorker()
        application.delegate = worker
        withExtendedLifetime(worker) { application.run() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task {
            do {
                guard urls.count == 1, let url = urls.first, let file = CompressionFile(url) else {
                    throw WorkerError.invalidSelection
                }
                let worker = Task.detached(priority: .userInitiated) {
                    let contents = try await Self.compress(file)
                    try file.saveCompressedCopy(contents)
                }
                try await worker.value
            } catch {
                application.activate()
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Could not create a compressed copy"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
            application.terminate(nil)
        }
    }

    nonisolated private static func compress(_ file: CompressionFile) async throws -> CompressionFile.Contents {
        switch file.format {
        case .pdf:
            let engine = Bundle.main.bundleURL
                .deletingLastPathComponent() // Helpers
                .deletingLastPathComponent() // App's Contents
                .appendingPathComponent("Resources/Engine", isDirectory: true)
            switch try await PDFCompressor.compress(file.url, engineDirectory: engine) {
            case .compressed(let pdf): return pdf.contents
            case .alreadyBelowLimit(let contents): return contents
            case .noText: throw WorkerError.noText
            case .aboveLimit(let bytes): throw WorkerError.aboveLimit(bytes)
            }
        case .jpeg:
            switch try JPEGCompressor.compress(file.url) {
            case .compressed(let jpeg): return jpeg.contents
            case .alreadyBelowLimit(let contents): return contents
            case .aboveLimit(let bytes): throw WorkerError.aboveLimit(bytes)
            }
        }
    }

    private enum WorkerError: LocalizedError {
        case invalidSelection
        case noText
        case aboveLimit(Int)

        var errorDescription: String? {
            switch self {
            case .invalidSelection: "Select one PDF, JPG, or JPEG file."
            case .noText: "Export a PDF with selectable text and try again."
            case .aboveLimit(let bytes):
                "Could not reach 1 MB. The smallest result was \(bytes.formatted(.number)) bytes."
            }
        }
    }
}
