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
                Text("Compress PDF")
                    .font(.system(size: 29, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Keep text selectable and aim for an upload size under 1 MB.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var filePicker: some View {
        HStack(spacing: 14) {
            Image(systemName: model.source == nil ? "tray.and.arrow.down" : "doc.fill")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(model.source?.lastPathComponent ?? "Drop a PDF here")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.source?.lastPathComponent ?? "Drop a PDF here")
                Text(model.fileDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(model.source == nil ? "Choose PDF…" : "Change PDF…", action: model.chooseFile)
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
            guard !model.isWorking, urls.count == 1, let url = urls.first,
                  url.isFileURL, url.pathExtension.lowercased() == "pdf" else { return false }
            model.select(url)
            return true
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
                Text("Compressing images and checking text…")
                    .font(.callout)
            }
        case .alreadySmall(let bytes):
            note("Already under 1 MB", detail: "Your original is \(exactBytes(bytes)) and has selectable text.", icon: "checkmark.circle.fill", color: .green)
        case .noText:
            note(
                "No selectable text found",
                detail: "Export a PDF with selectable text from the source document, then try that copy.",
                icon: "doc.text.magnifyingglass", color: .orange
            )
        case .result(let pdf):
            note(
                "Under 1 MB · Original text verified",
                detail: "\(exactBytes(pdf.originalBytes)) → \(exactBytes(pdf.data.count))",
                icon: "checkmark.circle.fill", color: .green
            )
        case .aboveLimit(let bytes):
            note(
                "Could not reach 1 MB",
                detail: "The smallest version that retained the original text was \(exactBytes(bytes)).",
                icon: "exclamationmark.circle.fill", color: .orange
            )
        case .failed(let message):
            note("Could not process this PDF", detail: message, icon: "exclamationmark.circle.fill", color: .orange)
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
            case .result(let pdf):
                Button("Save Copy…") { model.save(pdf) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            case .ready:
                Button("Compress") { model.compress() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.source == nil)
            case .alreadySmall, .noText, .aboveLimit, .failed:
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

private func exactBytes(_ bytes: Int) -> String {
    "\(bytes.formatted(.number.locale(Locale(identifier: "en_US")))) bytes"
}

@MainActor
private final class CompressionModel: ObservableObject {
    enum Stage {
        case ready
        case working
        case alreadySmall(Int)
        case noText
        case result(CompressedPDF)
        case aboveLimit(Int)
        case failed(String)
    }

    @Published private(set) var source: URL?
    @Published private(set) var stage = Stage.ready
    @Published private(set) var saveFeedback: String?
    @Published var isDropTarget = false
    @Published private var job: Task<Void, Never>?

    var isWorking: Bool { job != nil }

    var fileDetail: String {
        guard let source else { return "One file at a time" }
        guard let size = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return "PDF document" }
        return exactBytes(size)
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a PDF"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            select(url)
        }
    }

    func select(_ url: URL) {
        source = url
        stage = .ready
        saveFeedback = nil
    }

    func compress() {
        guard let source, job == nil else { return }
        stage = .working
        saveFeedback = nil
        let worker = Task.detached(priority: .userInitiated) {
            try await PDFCompressor.compress(source)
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
                switch outcome {
                case .alreadyBelowLimit(let bytes): stage = .alreadySmall(bytes)
                case .compressed(let pdf): stage = .result(pdf)
                case .noText: stage = .noText
                case .aboveLimit(let bytes): stage = .aboveLimit(bytes)
                }
            } catch is CancellationError {
                stage = .ready
            } catch {
                stage = .failed((error as? PDFCompressionError)?.localizedDescription ?? "The local compression engine could not finish.")
            }
        }
    }

    func cancel() {
        job?.cancel()
    }

    func save(_ pdf: CompressedPDF) {
        guard let source else { return }
        let panel = NSSavePanel()
        panel.title = "Save a PDF copy"
        panel.prompt = "Save"
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = source.deletingLastPathComponent()
        panel.nameFieldStringValue = "\(source.deletingPathExtension().lastPathComponent)-under-1MB.pdf"
        if panel.runModal() == .OK, let destination = panel.url {
            do {
                try PDFCompressor.save(pdf, to: destination, source: source)
                saveFeedback = "Saved \(destination.lastPathComponent)."
            } catch {
                saveFeedback = (error as? PDFCompressionError)?.localizedDescription ?? "The copy could not be saved."
            }
        }
    }
}

private struct CompressionViewPreview: PreviewProvider {
    static var previews: some View {
        CompressionView().frame(width: 610, height: 500)
    }
}
