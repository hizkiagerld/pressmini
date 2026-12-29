import Foundation

enum FinderCompression {
    struct SizeWarning {
        let files: [CompressionFile]
        let remaining: Int

        var title: String {
            guard let format = files.first?.format, files.allSatisfy({ $0.format == format }) else {
                return "Some files exceed the size limits"
            }
            let subject = files.count == 1 ? "One \(format.label) exceeds" : "\(files.count) \(format.label)s exceed"
            return "\(subject) the \(format.inputLimitMB) MB limit"
        }

        var detail: String {
            var lines = files.prefix(5).map {
                "\($0.url.lastPathComponent) (\($0.format.inputLimitMB) MB maximum)"
            }
            if files.count > lines.count { lines.append("And \(files.count - lines.count) more.") }
            let action: String
            if remaining == 0 {
                action = "No copies will be created."
            } else {
                let skipped = files.count == 1 ? "this file" : "these files"
                action = "PressMini will skip \(skipped) and process the rest."
            }
            return lines.joined(separator: "\n") + "\n\n" + action
        }
    }

    struct Summary {
        let unavailable: Int
        let skipped: Int
        var savedURLs: [URL] = []
        var failures: [String] = []

        var saved: Int { savedURLs.count }
        var hasFailures: Bool { unavailable > 0 || !failures.isEmpty }

        var message: String {
            let count = saved + failures.count + unavailable + skipped
            if count == 1 { return "Could not create a compressed copy" }
            return "Saved \(saved) of \(count) copies"
        }

        var detail: String {
            var lines = Array(failures.prefix(5))
            if failures.count > lines.count {
                lines.append("And \(failures.count - lines.count) more.")
            }
            if skipped > 0 {
                lines.append(skipped == 1 ? "1 oversized file skipped." : "\(skipped) oversized files skipped.")
            }
            if unavailable > 0 {
                let count = unavailable == 1 ? "1 file" : "\(unavailable) files"
                lines.append("Finder could not provide \(count).")
            }
            return lines.joined(separator: "\n\n")
        }
    }

    struct Progress {
        let total: Int
        let saved: Int
        let failed: Int
        let skipped: Int

        var isFinished: Bool { saved + failed + skipped == total }
        var percent: Int { saved * 100 / total }

        init(total: Int, summary: Summary) {
            self.total = total
            saved = summary.saved
            failed = summary.failures.count + summary.unavailable
            skipped = summary.skipped
        }
    }

    private enum CopyResult {
        case saved(URL)
        case failed(String)
    }

    @MainActor
    static func run(
        _ urls: [URL], engine: URL, unavailable: Int = 0,
        onProgress: (Progress) -> Void = { _ in }, warn: (SizeWarning) -> Void
    ) async throws -> Summary {
        guard !urls.isEmpty else { throw WorkerError.invalidSelection }
        guard unavailable >= 0, urls.count <= CompressionBatch.maximumFileCount - unavailable else {
            throw WorkerError.tooManyFiles
        }
        // Report all size violations once, before any copies are written. readInput
        // still checks the file descriptor in case an input changes after this pass.
        var eligible: [URL] = []
        var oversized: [CompressionFile] = []
        for url in urls {
            if let file = CompressionFile(url), let size = file.size, size > file.format.inputByteLimit {
                oversized.append(file)
            } else {
                eligible.append(url)
            }
        }
        if !oversized.isEmpty {
            warn(SizeWarning(files: oversized, remaining: eligible.count))
        }
        var summary = Summary(unavailable: unavailable, skipped: oversized.count)
        guard !eligible.isEmpty else { return summary }
        let total = urls.count + unavailable
        onProgress(Progress(total: total, summary: summary))
        await CompressionBatch.run(eligible, operation: { url -> CopyResult in
            do {
                guard let file = CompressionFile(url) else { throw WorkerError.invalidSelection }
                let contents = try await compress(file, engine: engine)
                return .saved(try file.saveCompressedCopy(contents))
            } catch {
                return .failed("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }, onFinish: { _, result in
            switch result {
            case .saved(let url): summary.savedURLs.append(url)
            case .failed(let failure): summary.failures.append(failure)
            }
            onProgress(Progress(total: total, summary: summary))
        })
        return summary
    }

    private static func compress(_ file: CompressionFile, engine: URL) async throws -> CompressionFile.Contents {
        switch file.format {
        case .pdf:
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
        case .png:
            switch try await PNGCompressor.compress(file.url, engineDirectory: engine) {
            case .compressed(let contents, _, _), .alreadyBelowLimit(let contents): return contents
            case .aboveLimit(let bytes): throw WorkerError.aboveLimit(bytes)
            }
        }
    }

    private enum WorkerError: LocalizedError {
        case invalidSelection
        case tooManyFiles
        case noText
        case aboveLimit(Int)

        var errorDescription: String? {
            switch self {
            case .invalidSelection: "Select one or more PDF, JPG, JPEG, or PNG files."
            case .tooManyFiles: CompressionBatch.limitMessage
            case .noText: "Export a PDF with selectable text and try again."
            case .aboveLimit(let bytes):
                "Could not reach 1 MB. The smallest result was \(bytes.formatted(.number)) bytes."
            }
        }
    }
}
