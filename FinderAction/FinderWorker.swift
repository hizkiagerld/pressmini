import AppKit
import Darwin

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
                    let data = try await Self.compress(file)
                    try Self.save(data, for: file)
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

    nonisolated private static func compress(_ file: CompressionFile) async throws -> Data {
        switch file.format {
        case .pdf:
            let engine = Bundle.main.bundleURL
                .deletingLastPathComponent() // Helpers
                .deletingLastPathComponent() // App's Contents
                .appendingPathComponent("Resources/Engine", isDirectory: true)
            switch try await PDFCompressor.compress(file.url, engineDirectory: engine) {
            case .compressed(let pdf): return pdf.data
            case .alreadyBelowLimit(let data): return data
            case .noText: throw WorkerError.noText
            case .aboveLimit(let bytes): throw WorkerError.aboveLimit(bytes)
            }
        case .jpeg:
            switch try JPEGCompressor.compress(file.url) {
            case .compressed(let jpeg): return jpeg.data
            case .alreadyBelowLimit(let data): return data
            case .aboveLimit(let bytes): throw WorkerError.aboveLimit(bytes)
            }
        }
    }

    nonisolated private static func save(_ data: Data, for source: CompressionFile) throws {
        let fileManager = FileManager.default
        let stagingDirectory = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: source.url, create: true
        )
        defer { try? fileManager.removeItem(at: stagingDirectory) }
        let staged = stagingDirectory.appendingPathComponent("Output")
        try data.write(to: staged)

        let directory = source.url.deletingLastPathComponent()
        let base = source.url.deletingPathExtension().lastPathComponent
        let originalExtension = source.url.pathExtension
        let fileExtension = originalExtension.isEmpty ? source.format.copyExtension : originalExtension
        for copy in 1... {
            let name = copy == 1 ? "\(base)_compressed" : "\(base) (\(copy))_compressed"
            let destination = directory.appendingPathComponent(name).appendingPathExtension(fileExtension)
            // Claim the destination atomically when Finder actions run at the same time.
            let result = staged.withUnsafeFileSystemRepresentation { from in
                destination.withUnsafeFileSystemRepresentation { to in
                    guard let from, let to else { return EINVAL }
                    return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                }
            }
            if result == 0 { return }
            if result == EEXIST { continue }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(result), userInfo: [NSFilePathErrorKey: destination.path])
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
