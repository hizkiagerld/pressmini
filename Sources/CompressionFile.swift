import Darwin
import Foundation
import UniformTypeIdentifiers

struct CompressionFile: Sendable {
    enum Format: Sendable {
        case pdf
        case jpeg

        var contentType: UTType { self == .pdf ? .pdf : .jpeg }
        var copyExtension: String { self == .pdf ? "pdf" : "jpg" }
        var label: String { self == .pdf ? "PDF" : "JPEG" }
        var inputLimitMB: Int { self == .pdf ? 10 : 20 }
        var inputByteLimit: Int { inputLimitMB * 1_000_000 }
        var inputLimitMessage: String { "Choose a \(label) that is \(inputLimitMB) MB or smaller." }
    }

    static let byteLimit = 1_000_000

    enum InputError: LocalizedError {
        case unreadable
        case inputTooLarge(Format)

        var errorDescription: String? {
            switch self {
            case .unreadable: "This file could not be opened for reading."
            case .inputTooLarge(let format): format.inputLimitMessage
            }
        }
    }

    let url: URL
    let format: Format

    init?(_ url: URL) {
        guard url.isFileURL else { return nil }
        switch url.pathExtension.lowercased() {
        case "pdf":
            format = .pdf
        case "jpg", "jpeg":
            format = .jpeg
        default:
            let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
            if type?.conforms(to: .pdf) == true {
                format = .pdf
            } else if type?.conforms(to: .jpeg) == true {
                format = .jpeg
            } else {
                return nil
            }
        }
        self.url = url
    }

    var size: Int? {
        try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    }

    static func readInput(_ url: URL, as format: Format) throws -> Data {
        let inputByteLimit = format.inputByteLimit
        let descriptor = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { throw InputError.unreadable }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }

        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw InputError.unreadable
        }
        guard info.st_size <= inputByteLimit else { throw InputError.inputTooLarge(format) }

        // Bound the read even if the file grows after the size check.
        guard let data = try? file.read(upToCount: inputByteLimit + 1) else {
            throw InputError.unreadable
        }
        guard data.count <= inputByteLimit else { throw InputError.inputTooLarge(format) }
        return data
    }

    func saveCopy(_ data: Data, to destination: URL) throws {
        let resolvedSource = url.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedDestination = destination.standardizedFileURL.resolvingSymlinksInPath()
        let sourceID = try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let destinationID = try? destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        guard resolvedSource != resolvedDestination, sourceID?.isEqual(destinationID) != true else {
            throw SaveError.wouldReplaceOriginal
        }
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            throw SaveError.saveFailed
        }
    }

    private enum SaveError: LocalizedError {
        case wouldReplaceOriginal
        case saveFailed

        var errorDescription: String? {
            switch self {
            case .wouldReplaceOriginal:
                "Choose a different name or location to keep the original file."
            case .saveFailed:
                "The copy could not be saved. Choose a writable location and try again."
            }
        }
    }
}
