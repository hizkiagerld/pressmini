import Foundation
import OSLog
import PDFKit

struct CompressedPDF: Sendable {
    let contents: CompressionFile.Contents
    let originalBytes: Int
}

enum PDFCompressionOutcome: Sendable {
    case alreadyBelowLimit(CompressionFile.Contents)
    case compressed(CompressedPDF)
    case noText
    case aboveLimit(smallestBytes: Int)
}

enum PDFCompressionError: LocalizedError {
    case unreadable
    case protected
    case interactive
    case invalidStructure
    case engineFailed
    case verificationFailed

    var title: String {
        switch self {
        case .invalidStructure:
            "Could not read the PDF structure"
        case .engineFailed:
            "PDF compression engine failed"
        case .verificationFailed:
            "Could not verify the compressed PDF"
        default:
            "Could not process this PDF"
        }
    }

    var errorDescription: String? {
        switch self {
        case .unreadable:
            "This file could not be opened as a PDF."
        case .protected:
            "Choose an unprotected PDF."
        case .interactive:
            "This PDF contains an interactive form or digital signature. Choose a regular PDF."
        case .invalidStructure:
            "PressMini could not read the PDF’s internal structure. Export a fresh copy from the source document and try again."
        case .engineFailed:
            "The local compression engine did not finish successfully."
        case .verificationFailed:
            "The result did not pass the text or layout check."
        }
    }
}

enum PDFCompressor {
    private static let logger = Logger(subsystem: "local.pressmini.pdf", category: "PDFCompression")

    private struct EngineReply: Decodable {
        enum Status: String, Decodable {
            case alreadySmall, compressed, noText, aboveLimit, protected, interactive
            case invalidStructure, verificationFailed
        }

        let status: Status
        let bytes: Int?
        let diagnostic: String?
    }

    static func compress(
        _ url: URL,
        engineDirectory: URL? = Bundle.main.resourceURL?.appendingPathComponent("Engine", isDirectory: true)
    ) async throws -> PDFCompressionOutcome {
        let inputContents = try CompressionFile.readInput(url, as: .pdf)
        let original = inputContents.data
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
        let reply = try await runEngine(input: input, output: output, engineDirectory: engineDirectory)
        try Task.checkCancellation()

        switch reply.status {
        case .noText:
            return .noText
        case .protected:
            throw PDFCompressionError.protected
        case .interactive:
            throw PDFCompressionError.interactive
        case .invalidStructure:
            logger.error("Input PDF structure check failed: \(reply.diagnostic ?? "unknown", privacy: .public)")
            throw PDFCompressionError.invalidStructure
        case .verificationFailed:
            logger.error("Engine verification rejected a candidate below the size limit.")
            throw PDFCompressionError.verificationFailed
        case .alreadySmall:
            return .alreadyBelowLimit(inputContents)
        case .aboveLimit:
            guard let bytes = reply.bytes else { throw PDFCompressionError.engineFailed }
            return .aboveLimit(smallestBytes: bytes)
        case .compressed:
            guard let data = try? Data(contentsOf: output), data.count < CompressionFile.byteLimit,
                  data.count == reply.bytes,
                  let compressed = PDFDocument(data: data),
                  preservesPageContent(from: document, in: compressed) else {
                logger.error("The compressed output failed the size or PDFKit content check.")
                throw PDFCompressionError.verificationFailed
            }
            return .compressed(CompressedPDF(
                contents: inputContents.replacingData(with: data), originalBytes: original.count
            ))
        }
    }

    private static func runEngine(input: URL, output: URL, engineDirectory: URL?) async throws -> EngineReply {
        guard let engine = engineDirectory else { throw PDFCompressionError.engineFailed }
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
            logger.error("Could not launch the PDF engine: \(error.localizedDescription, privacy: .private)")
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
        guard process.terminationStatus == 0 else {
            logger.error("PDF engine exited with status \(process.terminationStatus, privacy: .public).")
            throw PDFCompressionError.engineFailed
        }
        guard let reply = try? JSONDecoder().decode(EngineReply.self, from: stdout.fileHandleForReading.readDataToEndOfFile()) else {
            logger.error("PDF engine returned an invalid response.")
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
