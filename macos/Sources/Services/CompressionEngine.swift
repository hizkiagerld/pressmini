import Foundation
import OSLog

enum CompressionEngine {
    static var bundledDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Engine", isDirectory: true)
    }

    private static let logger = Logger(subsystem: "local.pressmini.pdf", category: "CompressionEngine")

    static func run<Reply: Decodable>(
        script: String, input: Data, fileExtension: String, directory: URL?, arguments: [String] = []
    ) async throws -> (Reply, Data?) {
        guard let directory else { throw EngineError.unavailable }
        try Task.checkCancellation()
        let manager = FileManager.default
        let workspace = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(
            at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? manager.removeItem(at: workspace) }
        let source = workspace.appendingPathComponent("Input").appendingPathExtension(fileExtension)
        let target = workspace.appendingPathComponent("Output").appendingPathExtension(fileExtension)
        try input.write(to: source)

        let process = Process()
        let stdout = Pipe()
        process.executableURL = directory.appendingPathComponent("Python/bin/python3")
        process.arguments = ["-I", "-B", directory.appendingPathComponent(script).path, source.path, target.path] + arguments
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }
        while process.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            logger.error("Script \(script, privacy: .public) exited with status \(process.terminationStatus, privacy: .public).")
            throw EngineError.failed
        }
        let reply = try JSONDecoder().decode(Reply.self, from: stdout.fileHandleForReading.readDataToEndOfFile())
        // Read at most the limit. Callers only accept outputs strictly below it.
        let output: Data?
        if let handle = try? FileHandle(forReadingFrom: target) {
            defer { try? handle.close() }
            output = try handle.read(upToCount: CompressionFile.byteLimit)
        } else {
            output = nil
        }
        return (reply, output)
    }

    private enum EngineError: Error {
        case unavailable
        case failed
    }
}
