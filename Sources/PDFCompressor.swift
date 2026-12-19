import CoreGraphics
import Foundation
import PDFKit

struct CompressedPDF: Sendable {
    let data: Data
    let originalBytes: Int
    let isImageOnly: Bool
}

enum CompressionOutcome: Sendable {
    case alreadyBelowLimit(bytes: Int)
    case compressed(CompressedPDF)
    case offerImageMode
    case aboveLimit(smallestBytes: Int)
}

enum PDFCompressionError: LocalizedError {
    case unreadable
    case protected
    case interactive
    case annotations
    case renderFailed
    case wouldReplaceOriginal

    var errorDescription: String? {
        switch self {
        case .unreadable:
            "Berkas ini tidak bisa dibuka sebagai PDF."
        case .protected:
            "PDF ini dilindungi. Pilih PDF yang bisa dibuka dan dicetak tanpa pembatasan."
        case .interactive:
            "PDF ini berisi formulir interaktif atau tanda tangan digital. Pilih PDF biasa untuk uji ini."
        case .annotations:
            "Kompresi gambar bisa menghilangkan catatan atau markup pada PDF ini. Gunakan PDF tanpa markup untuk mode ini."
        case .renderFailed:
            "Salah satu halaman tidak bisa diubah menjadi gambar."
        case .wouldReplaceOriginal:
            "Pilih nama atau lokasi lain agar PDF asli tetap tersimpan."
        }
    }
}

enum PDFCompressor {
    static let limit = 1_000_000

    static func compress(_ url: URL, imageMode: Bool = false) throws -> CompressionOutcome {
        let original = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let document = PDFDocument(data: original) else {
            throw PDFCompressionError.unreadable
        }
        if document.isEncrypted || document.isLocked {
            throw PDFCompressionError.protected
        }
        guard document.pageCount > 0, let source = document.documentRef else {
            throw PDFCompressionError.unreadable
        }
        if original.count < limit {
            return .alreadyBelowLimit(bytes: original.count)
        }
        if hasInteractiveForm(source) {
            throw PDFCompressionError.interactive
        }

        if !imageMode {
            return try optimize(document, originalBytes: original.count)
        }

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else {
                throw PDFCompressionError.unreadable
            }
            if page.annotations.contains(where: { $0.type != "Link" }) {
                throw PDFCompressionError.annotations
            }
        }
        guard document.allowsPrinting else { throw PDFCompressionError.protected }

        var smallestBytes = original.count
        for profile in ImagePDFWriter.profiles {
            try Task.checkCancellation()
            let data = try autoreleasepool {
                try ImagePDFWriter.render(source, profile: profile)
            }
            smallestBytes = min(smallestBytes, data.count)
            if data.count < limit {
                guard PDFDocument(data: data)?.pageCount == document.pageCount else {
                    throw PDFCompressionError.renderFailed
                }
                return .compressed(CompressedPDF(data: data, originalBytes: original.count, isImageOnly: true))
            }
        }
        return .aboveLimit(smallestBytes: smallestBytes)
    }

    static func save(_ pdf: CompressedPDF, to destination: URL, source: URL) throws {
        let resolvedSource = source.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedDestination = destination.standardizedFileURL.resolvingSymlinksInPath()
        let sourceID = try? source.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let destinationID = try? destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        guard resolvedSource != resolvedDestination, sourceID?.isEqual(destinationID) != true else {
            throw PDFCompressionError.wouldReplaceOriginal
        }
        try pdf.data.write(to: destination, options: .atomic)
    }

    private static func optimize(_ document: PDFDocument, originalBytes: Int) throws -> CompressionOutcome {
        let options: [[PDFDocumentWriteOption: Any]] = [
            [:],
            [.optimizeImagesForScreenOption: true],
            [.saveImagesAsJPEGOption: true],
            [.optimizeImagesForScreenOption: true, .saveImagesAsJPEGOption: true],
        ]
        for settings in options {
            try Task.checkCancellation()
            let candidate = autoreleasepool { () -> Data? in
                guard let data = document.dataRepresentation(options: settings),
                      data.count < limit,
                      let output = PDFDocument(data: data),
                      preservesPageContent(from: document, in: output) else { return nil }
                return data
            }
            if let candidate {
                return .compressed(CompressedPDF(data: candidate, originalBytes: originalBytes, isImageOnly: false))
            }
        }
        return .offerImageMode
    }

    private static func hasInteractiveForm(_ document: CGPDFDocument) -> Bool {
        guard let catalog = document.catalog else { return false }
        var form: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form)
    }

    private static func preservesPageContent(from original: PDFDocument, in output: PDFDocument) -> Bool {
        guard original.pageCount == output.pageCount else { return false }
        for index in 0..<original.pageCount {
            guard let source = original.page(at: index), let saved = output.page(at: index),
                  source.string == saved.string,
                  source.rotation == saved.rotation,
                  source.bounds(for: .cropBox) == saved.bounds(for: .cropBox),
                  source.annotations.map(\.type) == saved.annotations.map(\.type) else { return false }
        }
        return true
    }
}
