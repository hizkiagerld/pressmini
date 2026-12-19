import Foundation
import UniformTypeIdentifiers

struct CompressionFile: Sendable {
    enum Format: Sendable {
        case pdf
        case jpeg

        var contentType: UTType { self == .pdf ? .pdf : .jpeg }
        var copyExtension: String { self == .pdf ? "pdf" : "jpg" }
        var label: String { self == .pdf ? "PDF" : "JPEG" }
    }

    static let byteLimit = 1_000_000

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
