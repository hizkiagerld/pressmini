import Foundation
import PDFKit

struct CompressedPDF: Sendable {
    let data: Data
    let originalBytes: Int
}

enum PDFCompressionOutcome: Sendable {
    case alreadyBelowLimit(bytes: Int)
    case compressed(CompressedPDF)
    case noText
    case aboveLimit(smallestBytes: Int)
}

enum PDFCompressionError: LocalizedError {
    case unreadable
    case protected
    case interactive
    case engineFailed
    case verificationFailed

    var errorDescription: String? {
        switch self {
        case .unreadable:
            "This file could not be opened as a PDF."
        case .protected:
            "Choose an unprotected PDF."
        case .interactive:
            "This PDF contains an interactive form or digital signature. Choose a regular PDF."
        case .engineFailed:
            "The local compression engine could not process this PDF."
        case .verificationFailed:
            "The result did not pass the text or layout check."
        }
    }
}

enum PDFCompressor {
    private struct EngineReply: Decodable {
        enum Status: String, Decodable {
            case alreadySmall, compressed, noText, aboveLimit, protected, interactive
        }

        let status: Status
        let bytes: Int?
    }

    static func compress(_ url: URL) async throws -> PDFCompressionOutcome {
        let original = try CompressionFile.readInput(url)
        guard let document = PDFDocument(data: original), document.pageCount > 0 else {
            throw PDFCompressionError.unreadable
        }
        if document.isEncrypted || document.isLocked {
            throw PDFCompressionError.protected
        }

        let fileManager = FileManager.default
        let workingDirectory = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(
            at: workingDirectory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? fileManager.removeItem(at: workingDirectory) }

        let input = workingDirectory.appendingPathComponent("Input.pdf")
        let output = workingDirectory.appendingPathComponent("Output.pdf")
        try original.write(to: input)
        let reply = try await runEngine(input: input, output: output)
        try Task.checkCancellation()

        switch reply.status {
        case .noText:
            return .noText
        case .protected:
            throw PDFCompressionError.protected
        case .interactive:
            throw PDFCompressionError.interactive
        case .alreadySmall:
            return .alreadyBelowLimit(bytes: original.count)
        case .aboveLimit:
            guard let bytes = reply.bytes else { throw PDFCompressionError.engineFailed }
            return .aboveLimit(smallestBytes: bytes)
        case .compressed:
            guard let data = try? Data(contentsOf: output), data.count < CompressionFile.byteLimit,
                  data.count == reply.bytes,
                  let compressed = PDFDocument(data: data),
                  preservesPageContent(from: document, in: compressed) else {
                throw PDFCompressionError.verificationFailed
            }
            return .compressed(CompressedPDF(data: data, originalBytes: original.count))
        }
    }

    private static func runEngine(input: URL, output: URL) async throws -> EngineReply {
        guard let resources = Bundle.main.resourceURL else { throw PDFCompressionError.engineFailed }
        let engine = resources.appendingPathComponent("Engine")
        let process = Process()
        let stdout = Pipe()
        process.executableURL = engine.appendingPathComponent("Python/bin/python3")
        process.arguments = ["-I", "-B", engine.appendingPathComponent("compress_pdf.py").path, input.path, output.path]
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        do {
            try process.run()
        } catch {
            throw PDFCompressionError.engineFailed
        }
        defer {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }
        while process.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard process.terminationStatus == 0,
              let reply = try? JSONDecoder().decode(EngineReply.self, from: stdout.fileHandleForReading.readDataToEndOfFile()) else {
            throw PDFCompressionError.engineFailed
        }
        return reply
    }

    private static func preservesPageContent(from original: PDFDocument, in output: PDFDocument) -> Bool {
        guard original.pageCount == output.pageCount else { return false }
        for index in 0..<original.pageCount {
            guard let source = original.page(at: index), let saved = output.page(at: index),
                  source.string == saved.string,
                  source.rotation == saved.rotation,
                  matches(source.bounds(for: .cropBox), saved.bounds(for: .cropBox)),
                  matches(source.bounds(for: .mediaBox), saved.bounds(for: .mediaBox)),
                  source.annotations.map(\.type) == saved.annotations.map(\.type) else { return false }
        }
        return true
    }

    private static func matches(_ original: CGRect, _ copy: CGRect) -> Bool {
        // Allow rounding when identical PDF coordinates are serialized by a different writer.
        let tolerance = 0.000_001
        return abs(original.minX - copy.minX) < tolerance
            && abs(original.minY - copy.minY) < tolerance
            && abs(original.width - copy.width) < tolerance
            && abs(original.height - copy.height) < tolerance
    }
}
