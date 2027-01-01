import Foundation
import UniformTypeIdentifiers

struct CompressionFile: Sendable {
    enum Format: CaseIterable, Sendable {
        case pdf
        case jpeg
        case png

        static let contentTypes = allCases.map(\.contentType)

        var contentType: UTType {
            switch self {
            case .pdf: .pdf
            case .jpeg: .jpeg
            case .png: .png
            }
        }
        var copyExtension: String {
            switch self {
            case .pdf: "pdf"
            case .jpeg: "jpg"
            case .png: "png"
            }
        }
        var label: String {
            switch self {
            case .pdf: "PDF"
            case .jpeg: "JPEG"
            case .png: "PNG"
            }
        }
        var inputLimitMB: Int { self == .pdf ? 10 : 20 }
        var inputByteLimit: Int { inputLimitMB * 1_000_000 }
        var inputLimitMessage: String { "Choose a \(label) that is \(inputLimitMB) MB or smaller." }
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
        case "png":
            format = .png
        default:
            guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                  let detected = Format.allCases.first(where: { type.conforms(to: $0.contentType) }) else { return nil }
            format = detected
        }
        self.url = url
    }

    var size: Int? {
        try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    }
}
