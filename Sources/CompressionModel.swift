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

    struct Item {
        let file: CompressionFile
        let size: Int?
        var stage: Stage
        var isSaved = false

        var hasUnsavedCopy: Bool { !isSaved && stage.contents != nil }

        init(file: CompressionFile, size: Int?) {
            self.file = file
            self.size = size
            stage = (size ?? 0) > file.format.inputByteLimit ? .inputTooLarge(file.format) : .ready
        }
    }

    struct BatchProgress {
        let total: Int
        var compressed = 0
        var skipped = 0
        var failed = 0

        var remaining: Int { total - compressed - skipped - failed }
        var fraction: Double { total == 0 ? 0 : Double(compressed) / Double(total) }
        var percent: Int { Int(fraction * 100) }
    }

    // Each active file needs its own decoded images or PDF engine process.
    private static let parallelLimit = min(3, ProcessInfo.processInfo.activeProcessorCount)
    private let pickerDelegate = CompressionPickerDelegate()

    @Published private(set) var items: [Item] = []
    @Published private(set) var isBatch = false
    @Published private(set) var selectionFeedback: String?
    @Published private(set) var saveFeedback: String?
    @Published private(set) var isSaving = false
    @Published private(set) var showsSelectionLimit = false
    @Published var isDropTarget = false
    @Published private var isChoosingFiles = false
    @Published private var selectionJob: Task<Void, Never>?
    @Published private var job: Task<Void, Never>?

    var isSelecting: Bool { selectionJob != nil }
    var isWorking: Bool { job != nil }
    var isBusy: Bool { isChoosingFiles || isSelecting || isWorking || isSaving || showsSelectionLimit }
    var canCompress: Bool { items.contains { $0.stage.isReady } }
    var canSaveBatch: Bool { items.contains { $0.hasUnsavedCopy } }
    var batchProgress: BatchProgress {
        items.reduce(into: BatchProgress(total: items.count)) { progress, item in
            switch item.stage {
            case .ready, .working: break
            case .compressed: progress.compressed += 1
            case .alreadySmall: progress.skipped += 1
            default: progress.failed += 1
            }
        }
    }

    func chooseFiles() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Files or Folders"
        panel.message = "PDFs and JPEGs under 1 MB are unavailable."
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.pdf, .jpeg]
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.delegate = pickerDelegate
        isChoosingFiles = true
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            self.isChoosingFiles = false
            if response == .OK { self.select(panel.urls) }
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    @discardableResult
    func select(_ urls: [URL], compressWhenReady: Bool = false) -> Bool {
        guard !isBusy, urls.contains(where: \.isFileURL) else { return false }
        let worker = Task.detached(priority: .userInitiated) { CompressionSelection(urls: urls) }
        selectionFeedback = nil
        selectionJob = Task {
            let selection = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            selectionJob = nil
            guard !Task.isCancelled else { return }
            if selection.exceedsFileLimit {
                showsSelectionLimit = true
                return
            }
            items = selection.files.map { Item(file: $0.file, size: $0.size) }
            isBatch = selection.isBatch && !items.isEmpty
            selectionFeedback = selection.feedback
            saveFeedback = nil
            if compressWhenReady { compress() }
        }
        return true
    }

    func dismissSelectionLimit() {
        guard showsSelectionLimit else { return }
        items = []
        isBatch = false
        selectionFeedback = nil
        saveFeedback = nil
        showsSelectionLimit = false
    }

    func open(_ url: URL) {
        guard !isBusy else {
            selectionFeedback = "Finish the current operation, then try again."
            return
        }
        select([url], compressWhenReady: true)
    }

    func compress() {
        guard !isBusy, canCompress else { return }
        saveFeedback = nil
        let showsJPEGPreview = !isBatch
        let pending = items.indices.filter { items[$0].stage.isReady }
        job = Task {
            defer { job = nil }
            await withTaskGroup(of: (index: Int, stage: Stage?).self) { group in
                var remaining = pending.makeIterator()

                @MainActor
                func startNext() {
                    guard !Task.isCancelled, let index = remaining.next() else { return }
                    let file = items[index].file
                    let started = group.addTaskUnlessCancelled(priority: .userInitiated) {
                        do {
                            return (index, try await Self.compress(file, showsJPEGPreview: showsJPEGPreview))
                        } catch is CancellationError {
                            return (index, nil)
                        } catch {
                            return (index, Self.failure(for: file, error: error))
                        }
                    }
                    if started { items[index].stage = .working }
                }

                for _ in 0..<min(Self.parallelLimit, pending.count) {
                    startNext()
                }
                while let result = await group.next() {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    items[result.index].stage = result.stage ?? .ready
                    startNext()
                }
            }
            for index in pending {
                if case .working = items[index].stage { items[index].stage = .ready }
            }
        }
    }

    private nonisolated static func compress(_ file: CompressionFile, showsJPEGPreview: Bool) async throws -> Stage {
        try Task.checkCancellation()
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

    private nonisolated static func failure(for file: CompressionFile, error: Error) -> Stage {
        if case CompressionFile.InputError.inputTooLarge(let format) = error {
            return .inputTooLarge(format)
        }
        if let error = error as? PDFCompressionError {
            return .failed(title: error.title, detail: error.localizedDescription)
        }
        return .failed(title: "Could not process this \(file.format.label)", detail: error.localizedDescription)
    }

    func cancel() {
        selectionJob?.cancel()
        job?.cancel()
    }

    func save() {
        guard !isBusy, !isBatch, let item = items.first, let contents = item.stage.contents else { return }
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
                _ = try await Task.detached(priority: .userInitiated) {
                    try source.saveCompressedCopy(contents, in: directory)
                }.value
                saved += 1
                items[index].isSaved = true
            } catch {
                failed += 1
            }
        }
        let summary = saved == 1 ? "Saved 1 copy." : "Saved \(saved) copies."
        saveFeedback = failed == 0 ? summary : "\(summary) Could not save \(failed)."
    }
}
