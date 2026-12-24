import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CompressionView: View {
    @StateObject private var model = CompressionModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            filePicker
            status
            Spacer(minLength: 0)
            Divider()
            footer
        }
        .padding(28)
        .background(Color(nsColor: .windowBackgroundColor))
        .onOpenURL { model.open($0) }
        .onDisappear { model.cancel() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "arrow.down.document.fill")
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 54, height: 54)
                .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Compress Files")
                    .font(.system(size: 29, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("PDF, JPG, or JPEG · Under 1 MB")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Maximum input: PDF \(CompressionFile.Format.pdf.inputLimitMB) MB · JPG/JPEG \(CompressionFile.Format.jpeg.inputLimitMB) MB")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var filePicker: some View {
        HStack(spacing: 14) {
            Image(systemName: model.sourceIcon)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(model.source?.url.lastPathComponent ?? "Drop a PDF or JPEG here")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.source?.url.lastPathComponent ?? "Drop a PDF or JPEG here")
                Text(model.fileDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(model.source == nil ? "Choose File…" : "Change File…", action: model.chooseFile)
                .keyboardShortcut("o", modifiers: .command)
                .disabled(model.isWorking)
        }
        .padding(18)
        .frame(minHeight: 96)
        .background(
            model.isDropTarget ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    model.isDropTarget ? Color.accentColor : Color.secondary.opacity(0.45),
                    style: StrokeStyle(lineWidth: 1, dash: model.source == nil ? [5, 4] : [])
                )
                .allowsHitTesting(false)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first else { return false }
            return model.select(url)
        } isTargeted: { model.isDropTarget = $0 && !model.isWorking }
    }

    @ViewBuilder
    private var status: some View {
        switch model.stage {
        case .ready:
            EmptyView()
        case .working:
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(model.source?.format == .jpeg ? "Compressing JPEG…" : "Compressing images and checking text…")
                    .font(.callout)
            }
        case .alreadySmall(let bytes):
            note(
                "Already under 1 MB",
                detail: model.source?.format == .jpeg
                    ? "Your original JPEG is \(exactBytes(bytes))."
                    : "Your original is \(exactBytes(bytes)) and has selectable text.",
                icon: "checkmark.circle.fill",
                color: .green
            )
        case .noText:
            note(
                "No selectable text found",
                detail: "Export a PDF with selectable text from the source document, then try that copy.",
                icon: "doc.text.magnifyingglass", color: .orange
            )
        case .pdfResult(let pdf):
            note(
                "Under 1 MB · Original text verified",
                detail: "\(exactBytes(pdf.originalBytes)) → \(exactBytes(pdf.contents.data.count))",
                icon: "checkmark.circle.fill", color: .green
            )
        case .jpegResult(let jpeg):
            JPEGResultView(jpeg: jpeg)
        case .aboveLimit(let bytes):
            note(
                "Could not reach 1 MB",
                detail: model.source?.format == .jpeg
                    ? "The smallest JPEG within the quality and dimension limits was \(exactBytes(bytes))."
                    : "The smallest version that retained the original text was \(exactBytes(bytes)).",
                icon: "exclamationmark.circle.fill", color: .orange
            )
        case .inputTooLarge(let format):
            note(
                "\(format.label) exceeds \(format.inputLimitMB) MB",
                detail: format.inputLimitMessage,
                icon: "exclamationmark.triangle.fill",
                color: .orange
            )
        case .failed(let title, let detail):
            note(title, detail: detail, icon: "exclamationmark.circle.fill", color: .orange)
        }

        if let message = model.saveFeedback {
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Label("Processed on this Mac", systemImage: "lock")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            switch model.stage {
            case .working:
                Button("Cancel", action: model.cancel)
            case .pdfResult, .jpegResult:
                Button("Save Copy…", action: model.save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            case .ready:
                Button("Compress") { model.compress() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.source == nil)
            case .alreadySmall, .noText, .aboveLimit, .inputTooLarge, .failed:
                EmptyView()
            }
        }
        .controlSize(.large)
    }

    private func note(_ title: String, detail: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 21)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }
}

func exactBytes(_ bytes: Int) -> String {
    "\(bytes.formatted(.number.locale(Locale(identifier: "en_US")))) bytes"
}

@MainActor
private final class CompressionModel: ObservableObject {
    enum Stage: Sendable {
        case ready
        case working
        case alreadySmall(Int)
        case noText
        case pdfResult(CompressedPDF)
        case jpegResult(CompressedJPEG)
        case aboveLimit(Int)
        case inputTooLarge(CompressionFile.Format)
        case failed(title: String, detail: String)
    }

    @Published private(set) var source: CompressionFile?
    @Published private(set) var stage = Stage.ready
    @Published private(set) var saveFeedback: String?
    @Published var isDropTarget = false
    @Published private var job: Task<Void, Never>?

    var isWorking: Bool { job != nil }

    var sourceIcon: String {
        switch source?.format {
        case .pdf: "doc.fill"
        case .jpeg: "photo"
        case nil: "tray.and.arrow.down"
        }
    }

    var fileDetail: String {
        guard let source else { return "One file at a time" }
        guard let size = source.size else { return source.format.label }
        return exactBytes(size)
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a PDF or JPEG"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.pdf, .jpeg]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            select(url)
        }
    }

    @discardableResult
    func select(_ url: URL) -> Bool {
        guard !isWorking, let file = CompressionFile(url) else { return false }
        source = file
        stage = (file.size ?? 0) > file.format.inputByteLimit ? .inputTooLarge(file.format) : .ready
        saveFeedback = nil
        return true
    }

    func open(_ url: URL) {
        guard !isWorking else {
            saveFeedback = "Finish or cancel the current compression, then try again."
            return
        }
        if select(url) { compress() }
    }

    func compress() {
        guard let source, job == nil, case .ready = stage else { return }
        stage = .working
        saveFeedback = nil
        let worker = Task.detached(priority: .userInitiated) { () async throws -> Stage in
            switch source.format {
            case .pdf:
                switch try await PDFCompressor.compress(source.url) {
                case .alreadyBelowLimit(let contents): return .alreadySmall(contents.data.count)
                case .compressed(let pdf): return .pdfResult(pdf)
                case .noText: return .noText
                case .aboveLimit(let bytes): return .aboveLimit(bytes)
                }
            case .jpeg:
                switch try JPEGCompressor.compress(source.url) {
                case .alreadyBelowLimit(let contents): return .alreadySmall(contents.data.count)
                case .compressed(let jpeg): return .jpegResult(jpeg)
                case .aboveLimit(let bytes): return .aboveLimit(bytes)
                }
            }
        }
        job = Task {
            defer { job = nil }
            do {
                let outcome = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                stage = outcome
            } catch is CancellationError {
                stage = .ready
            } catch CompressionFile.InputError.inputTooLarge(let format) {
                stage = .inputTooLarge(format)
            } catch let error as PDFCompressionError {
                stage = .failed(title: error.title, detail: error.localizedDescription)
            } catch {
                stage = .failed(title: "Could not process this \(source.format.label)", detail: error.localizedDescription)
            }
        }
    }

    func cancel() {
        job?.cancel()
    }

    func save() {
        guard let source else { return }
        let contents: CompressionFile.Contents
        switch stage {
        case .pdfResult(let pdf): contents = pdf.contents
        case .jpegResult(let jpeg): contents = jpeg.contents
        default: return
        }
        let panel = NSSavePanel()
        panel.title = "Save a \(source.format.label) copy"
        panel.prompt = "Save"
        panel.allowedContentTypes = [source.format.contentType]
        panel.directoryURL = source.url.deletingLastPathComponent()
        panel.nameFieldStringValue = "\(source.url.deletingPathExtension().lastPathComponent)-under-1MB.\(source.format.copyExtension)"
        let finish: (NSApplication.ModalResponse) -> Void = { response in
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
}

private struct CompressionViewPreview: PreviewProvider {
    static var previews: some View {
        CompressionView().frame(width: 610, height: 500)
    }
}
