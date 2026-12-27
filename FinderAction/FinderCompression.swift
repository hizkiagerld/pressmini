import Foundation

enum FinderCompression {
    struct Summary {
        let unavailable: Int
        var saved = 0
        var failures: [String] = []

        var hasFailures: Bool { unavailable > 0 || !failures.isEmpty }

        var message: String {
            let count = saved + failures.count + unavailable
            if count == 1 { return "Could not create a compressed copy" }
            return "Saved \(saved) of \(count) copies"
        }

        var detail: String {
            var lines = Array(failures.prefix(5))
            if failures.count > lines.count {
                lines.append("And \(failures.count - lines.count) more.")
            }
            if unavailable > 0 {
                let count = unavailable == 1 ? "1 file" : "\(unavailable) files"
                lines.append("Finder could not provide \(count).")
            }
            return lines.joined(separator: "\n\n")
        }
    }

    @MainActor
    static func run(_ urls: [URL], engine: URL, unavailable: Int = 0) async throws -> Summary {
        guard !urls.isEmpty else { throw WorkerError.invalidSelection }
        guard unavailable >= 0, urls.count <= CompressionBatch.maximumFileCount - unavailable else {
            throw WorkerError.tooManyFiles
        }
        var summary = Summary(unavailable: unavailable)
        await CompressionBatch.run(urls, operation: { url -> String? in
            do {
                guard let file = CompressionFile(url) else { throw WorkerError.invalidSelection }
                let contents = try await compress(file, engine: engine)
                try file.saveCompressedCopy(contents)
                return nil
            } catch {
                return "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        }, onFinish: { _, failure in
            if let failure {
                summary.failures.append(failure)
            } else {
                summary.saved += 1
            }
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
        }
    }

    private enum WorkerError: LocalizedError {
        case invalidSelection
        case tooManyFiles
        case noText
        case aboveLimit(Int)

        var errorDescription: String? {
            switch self {
            case .invalidSelection: "Select one or more PDF, JPG, or JPEG files."
            case .tooManyFiles: CompressionBatch.limitMessage
            case .noText: "Export a PDF with selectable text and try again."
            case .aboveLimit(let bytes):
                "Could not reach 1 MB. The smallest result was \(bytes.formatted(.number)) bytes."
            }
        }
    }
}
