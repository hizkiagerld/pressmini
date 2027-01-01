import Combine
import Foundation

@MainActor
final class CompressionViewModel: ObservableObject {
    enum SelectionAlert {
        case tooManyFiles
        case allUnderLimit(Int)
        case skipUnderLimit(Int)

        var title: String {
            switch self {
            case .tooManyFiles: CompressionBatch.limitMessage
            case .allUnderLimit(let count): CompressionSelection.underLimitMessage(for: count)
            case .skipUnderLimit(let count):
                count == 1 ? "1 selected file is already under 1 MB." : CompressionSelection.underLimitMessage(for: count)
            }
        }
    }

    private let picker: any FilePicking
    private let compression: CompressionService

    init(picker: any FilePicking = FilePickerService(), compression: CompressionService = CompressionService()) {
        self.picker = picker
        self.compression = compression
    }

    @Published private(set) var items: [CompressionItem] = []
    @Published private(set) var isBatch = false
    @Published private(set) var underLimitCount = 0
    @Published private(set) var hasStartedCompression = false
    @Published private(set) var selectionFeedback: String?
    @Published private(set) var saveFeedback: String?
    @Published private(set) var isSaving = false
    @Published private(set) var selectionAlert: SelectionAlert?
    @Published var isDropTarget = false
    @Published private var isChoosingFiles = false
    @Published private var selectionJob: Task<Void, Never>?
    @Published private var job: Task<Void, Never>?

    var isSelecting: Bool { selectionJob != nil }
    var isWorking: Bool { job != nil }
    var isBusy: Bool { isChoosingFiles || isSelecting || isWorking || isSaving || selectionAlert != nil }
    var canCompress: Bool { items.contains { $0.stage.isReady } }
    var savedURLs: [URL] { items.compactMap(\.savedURL) }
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
        isChoosingFiles = true
        Task {
            let urls = await picker.chooseFiles()
            isChoosingFiles = false
            if !urls.isEmpty { select(urls) }
        }
    }

    @discardableResult
    func select(_ urls: [URL], compressWhenReady: Bool = false) -> Bool {
        guard !isBusy, urls.contains(where: \.isFileURL) else { return false }
        let worker = Task.detached(priority: .userInitiated) { FileSelectionService.scan(urls) }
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
                selectionAlert = .tooManyFiles
                return
            }
            items = selection.files.map { CompressionItem(file: $0.file, size: $0.size) }
            isBatch = selection.isBatch && !items.isEmpty
            underLimitCount = selection.underLimitCount
            hasStartedCompression = false
            saveFeedback = nil
            if !compressWhenReady && selection.files.isEmpty && selection.underLimitCount > 0 {
                selectionAlert = .allUnderLimit(selection.underLimitCount)
                return
            }
            selectionFeedback = selection.feedback
            if compressWhenReady { compress() }
        }
        return true
    }

    func discardSelection() {
        guard selectionAlert != nil else { return }
        items = []
        isBatch = false
        underLimitCount = 0
        hasStartedCompression = false
        isDropTarget = false
        selectionFeedback = nil
        saveFeedback = nil
        selectionAlert = nil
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
        if underLimitCount > 0 {
            selectionAlert = .skipUnderLimit(underLimitCount)
            return
        }
        startCompression()
    }

    func compressRemainingFiles() {
        guard case .skipUnderLimit = selectionAlert else { return }
        underLimitCount = 0
        selectionAlert = nil
        startCompression()
    }

    private func startCompression() {
        hasStartedCompression = true
        saveFeedback = nil
        let showsImagePreview = !isBatch
        let pending = items.indices.filter { items[$0].stage.isReady }
        job = Task { [compression] in
            defer { job = nil }
            let inputs = pending.map { (index: $0, file: items[$0].file) }
            await CompressionBatch.run(inputs, onStart: { input in
                items[input.index].stage = .working
            }, operation: { input -> CompressionStage in
                do {
                    let outcome = try await compression.compress(input.file)
                    return CompressionStage(outcome, showsImagePreview: showsImagePreview)
                } catch is CancellationError {
                    return .ready
                } catch {
                    return Self.failure(for: input.file, error: error)
                }
            }, onFinish: { input, stage in
                items[input.index].stage = stage
            })
            for index in pending {
                if case .working = items[index].stage { items[index].stage = .ready }
            }
        }
    }

    private nonisolated static func failure(for file: CompressionFile, error: Error) -> CompressionStage {
        if case FileStorageService.InputError.inputTooLarge(let format) = error {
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
        isSaving = true
        Task {
            defer { isSaving = false }
            guard let destination = await picker.saveDestination(for: source) else { return }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try FileStorageService.saveCopy(contents, from: source, to: destination)
                }.value
                items[0].savedURL = destination
                saveFeedback = "Saved \(destination.lastPathComponent)."
            } catch {
                saveFeedback = error.localizedDescription
            }
        }
    }

    func chooseOutputFolder() {
        guard !isBusy, canSaveBatch else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            let initial = items.first?.file.url.deletingLastPathComponent()
            guard let directory = await picker.chooseOutputFolder(in: initial) else { return }
            await saveBatch(to: directory)
        }
    }

    private func saveBatch(to directory: URL) async {
        saveFeedback = "Saving compressed copies…"
        var saved = 0
        var failed = 0
        for index in items.indices where items[index].hasUnsavedCopy {
            guard let contents = items[index].stage.contents else { continue }
            let source = items[index].file
            do {
                let destination = try await Task.detached(priority: .userInitiated) {
                    try FileStorageService.saveCompressedCopy(contents, from: source, in: directory)
                }.value
                saved += 1
                items[index].savedURL = destination
            } catch {
                failed += 1
            }
        }
        let summary = saved == 1 ? "Saved 1 copy." : "Saved \(saved) copies."
        saveFeedback = failed == 0 ? summary : "\(summary) Could not save \(failed)."
    }
}

private extension CompressionSelection {
    var feedback: String? {
        var messages: [String] = []
        if underLimitCount > 0 && files.isEmpty {
            messages.append(Self.underLimitMessage(for: underLimitCount))
        }
        if unsupportedCount > 0 {
            messages.append(unsupportedCount == 1 ? "1 unavailable or unsupported file skipped." : "\(unsupportedCount) unavailable or unsupported files skipped.")
        }
        if unreadableFolders > 0 {
            messages.append(unreadableFolders == 1 ? "1 folder could not be opened." : "\(unreadableFolders) folders could not be opened.")
        }
        if messages.isEmpty {
            return files.isEmpty ? "No PDFs, JPEGs, or PNGs found in the selected folders." : nil
        }
        return messages.joined(separator: " ")
    }

    static func underLimitMessage(for count: Int) -> String {
        count == 1 ? "Your selected file is already under 1 MB." : "\(count) selected files are already under 1 MB."
    }
}
