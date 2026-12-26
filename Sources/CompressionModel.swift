import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CompressionModel: ObservableObject {
    enum Stage: Sendable {
        case ready
        case working
        case alreadySmall(Int)
        case noText
        case compressed(CompressionFile.Contents, originalBytes: Int, jpegPreview: CompressedJPEG? = nil)
        case aboveLimit(Int)
        case inputTooLarge(CompressionFile.Format)
        case failed(title: String, detail: String)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }

        var contents: CompressionFile.Contents? {
            if case .compressed(let contents, _, _) = self { return contents }
            return nil
        }
    }

    struct Item: Identifiable {
        let file: CompressionFile
        let size: Int?
        var stage: Stage
        var savedURL: URL?
        var saveError: String?

        var id: URL { file.url.standardizedFileURL }
        var hasUnsavedCopy: Bool { savedURL == nil && stage.contents != nil }

        init(file: CompressionFile) {
            self.file = file
            size = file.size
            stage = (size ?? 0) > file.format.inputByteLimit ? .inputTooLarge(file.format) : .ready
        }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var selectionFeedback: String?
    @Published private(set) var saveFeedback: String?
    @Published private(set) var isSaving = false
    @Published var isDropTarget = false
    @Published private var job: Task<Void, Never>?

    var isWorking: Bool { job != nil }
    var isBusy: Bool { isWorking || isSaving }
    var isBatch: Bool { items.count > 1 }
    var canCompress: Bool { items.contains { $0.stage.isReady } }
    var canSaveBatch: Bool { items.contains { $0.hasUnsavedCopy } }
    var completedCount: Int {
        items.reduce(into: 0) { count, item in
            switch item.stage {
            case .ready, .working: break
            default: count += 1
            }
        }
    }

    func chooseFiles() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose PDFs or JPEGs"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.pdf, .jpeg]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            select(panel.urls)
        }
    }

    @discardableResult
    func select(_ urls: [URL]) -> Bool {
        guard !isBusy, !urls.isEmpty else { return false }
        var seen: Set<URL> = []
        var unsupported = 0
        let selected = urls.compactMap { url -> Item? in
            guard seen.insert(url.standardizedFileURL).inserted else { return nil }
            guard let file = CompressionFile(url) else {
                unsupported += 1
                return nil
            }
            return Item(file: file)
        }
        selectionFeedback = switch unsupported {
        case 0: nil
        case 1: "Skipped 1 unsupported file. Choose PDFs or JPEGs."
        default: "Skipped \(unsupported) unsupported files. Choose PDFs or JPEGs."
        }
        guard !selected.isEmpty else { return false }
        items = selected
        saveFeedback = nil
        return true
    }

    func open(_ url: URL) {
        guard !isBusy else {
            selectionFeedback = "Finish the current operation, then try again."
            return
        }
        if select([url]) { compress() }
    }

    func compress() {
        guard !isBusy, canCompress else { return }
        saveFeedback = nil
        let showsJPEGPreview = !isBatch
        job = Task {
            defer { job = nil }
            for index in items.indices where items[index].stage.isReady {
                guard !Task.isCancelled else { return }
                items[index].stage = .working
                let file = items[index].file
                let worker = Task.detached(priority: .userInitiated) {
                    try await Self.compress(file, showsJPEGPreview: showsJPEGPreview)
                }
                do {
                    let outcome = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                    items[index].stage = outcome
                } catch is CancellationError {
                    items[index].stage = .ready
                    return
                } catch {
                    if Task.isCancelled {
                        items[index].stage = .ready
                        return
                    }
                    items[index].stage = Self.failure(for: file, error: error)
                }
            }
        }
    }

    private nonisolated static func compress(_ file: CompressionFile, showsJPEGPreview: Bool) async throws -> Stage {
        switch file.format {
        case .pdf:
            switch try await PDFCompressor.compress(file.url) {
            case .alreadyBelowLimit(let contents): return .alreadySmall(contents.data.count)
            case .compressed(let pdf): return .compressed(pdf.contents, originalBytes: pdf.originalBytes)
            case .noText: return .noText
            case .aboveLimit(let bytes): return .aboveLimit(bytes)
            }
        case .jpeg:
            switch try JPEGCompressor.compress(file.url) {
            case .alreadyBelowLimit(let contents): return .alreadySmall(contents.data.count)
            case .compressed(let jpeg):
                return .compressed(jpeg.contents, originalBytes: jpeg.originalBytes, jpegPreview: showsJPEGPreview ? jpeg : nil)
            case .aboveLimit(let bytes): return .aboveLimit(bytes)
            }
        }
    }

    private static func failure(for file: CompressionFile, error: Error) -> Stage {
        if case CompressionFile.InputError.inputTooLarge(let format) = error {
            return .inputTooLarge(format)
        }
        if let error = error as? PDFCompressionError {
            return .failed(title: error.title, detail: error.localizedDescription)
        }
        return .failed(title: "Could not process this \(file.format.label)", detail: error.localizedDescription)
    }

    func cancel() {
        job?.cancel()
    }

    func save() {
        guard !isBusy, items.count == 1, let item = items.first, let contents = item.stage.contents else { return }
        let source = item.file
        let panel = NSSavePanel()
        panel.title = "Save a \(source.format.label) copy"
        panel.prompt = "Save"
        panel.allowedContentTypes = [source.format.contentType]
        panel.directoryURL = source.url.deletingLastPathComponent()
        panel.nameFieldStringValue = "\(source.url.deletingPathExtension().lastPathComponent)-under-1MB.\(source.format.copyExtension)"
        isSaving = true
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            defer { self.isSaving = false }
            guard response == .OK, let destination = panel.url else { return }
            do {
                try source.saveCopy(contents, to: destination)
                self.saveFeedback = "Saved \(destination.lastPathComponent)."
            } catch {
                self.saveFeedback = error.localizedDescription
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    func chooseOutputFolder() {
        guard !isBusy, canSaveBatch else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose a folder for compressed copies"
        panel.prompt = "Save Copies"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = items.first?.file.url.deletingLastPathComponent()
        isSaving = true
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let directory = panel.url else {
                self.isSaving = false
                return
            }
            Task { await self.saveBatch(to: directory) }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private func saveBatch(to directory: URL) async {
        defer { isSaving = false }
        saveFeedback = "Saving compressed copies…"
        var saved = 0
        var failed = 0
        for index in items.indices where items[index].hasUnsavedCopy {
            guard let contents = items[index].stage.contents else { continue }
            let source = items[index].file
            do {
                let destination = try await Task.detached(priority: .userInitiated) {
                    try source.saveCompressedCopy(contents, in: directory)
                }.value
                items[index].savedURL = destination
                items[index].saveError = nil
                saved += 1
            } catch {
                items[index].saveError = error.localizedDescription
                failed += 1
            }
        }
        let summary = saved == 1 ? "Saved 1 copy." : "Saved \(saved) copies."
        saveFeedback = failed == 0 ? summary : "\(summary) Could not save \(failed)."
    }
}
