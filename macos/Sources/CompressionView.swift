import AppKit
import SwiftUI

struct CompressionView: View {
    @StateObject var model = CompressionModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            filePicker
            if !model.isSelecting {
                if model.isBatch {
                    let progress = model.batchProgress
                    if model.hasStartedCompression {
                        BatchProgressView(progress: progress, isWorking: model.isWorking)
                    } else if progress.failed > 0 {
                        Text(progress.failed == 1
                             ? "1 file exceeds its format’s size limit."
                             : "\(progress.failed) files exceed their format’s size limit.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else if let item = model.items.first {
                    status(for: item)
                }
            }
            Spacer(minLength: 0)
            feedback
            Divider()
            footer
        }
        .padding(28)
        .background(Color(nsColor: .windowBackgroundColor))
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            model.select(urls)
        } isTargeted: { model.isDropTarget = $0 && !model.isBusy }
        .onOpenURL { model.open($0) }
        .onDisappear { model.cancel() }
        .alert(
            model.selectionAlert?.title ?? "",
            isPresented: Binding(
                get: { model.selectionAlert != nil },
                set: { if !$0 { model.discardSelection() } }
            ),
            presenting: model.selectionAlert
        ) { alert in
            switch alert {
            case .tooManyFiles, .allUnderLimit:
                Button("OK", action: model.discardSelection)
            case .skipUnderLimit:
                Button("Yes", action: model.compressRemainingFiles)
                Button("No", role: .cancel, action: model.discardSelection)
            }
        } message: { alert in
            if case .skipUnderLimit = alert {
                Text("Compress only the remaining files that are 1 MB or larger?")
            }
        }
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
                Text("PDF, JPG, JPEG, or PNG · Under 1 MB")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Maximum input: PDF \(CompressionFile.Format.pdf.inputLimitMB) MB · JPG/JPEG/PNG \(CompressionFile.Format.jpeg.inputLimitMB) MB")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var filePicker: some View {
        HStack(spacing: 14) {
            Image(systemName: pickerIcon)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(pickerTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(pickerTitle)
                if let pickerDetail {
                    Text(pickerDetail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button(model.items.isEmpty ? "Choose Files…" : "Change Files…", action: model.chooseFiles)
                .keyboardShortcut("o", modifiers: .command)
                .disabled(model.isBusy)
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
                    style: StrokeStyle(lineWidth: 1, dash: model.items.isEmpty ? [5, 4] : [])
                )
                .allowsHitTesting(false)
        }
    }

    private var pickerIcon: String {
        if model.isBatch { return "doc.on.doc" }
        switch model.items.first?.file.format {
        case .pdf: return "doc.fill"
        case .jpeg, .png: return "photo"
        case nil: return "tray.and.arrow.down"
        }
    }

    private var pickerTitle: String {
        if model.isSelecting { return "Checking selection…" }
        if model.isBatch {
            let count = model.items.count + model.underLimitCount
            return count == 1 ? "1 file selected" : "\(count) files selected"
        }
        return model.items.first?.file.url.lastPathComponent ?? "Drop files or folders here"
    }

    private var pickerDetail: String? {
        guard !model.isSelecting, !model.isBatch, let item = model.items.first else { return nil }
        return item.size.map(exactBytes) ?? item.file.format.label
    }

    @ViewBuilder
    private func status(for item: CompressionModel.Item) -> some View {
        let format = item.file.format
        switch item.stage {
        case .ready:
            EmptyView()
        case .working:
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(format == .pdf ? "Compressing images and checking text…" : "Compressing \(format.label)…")
                    .font(.callout)
            }
        case .alreadySmall(let bytes):
            note(
                "Already under 1 MB",
                detail: format != .pdf
                    ? "Your original \(format.label) is \(exactBytes(bytes))."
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
        case .compressed(let contents, let originalBytes, let imagePreview):
            if let imagePreview {
                ImageResultView(format: format, image: imagePreview, originalBytes: originalBytes, bytes: contents.data.count)
            } else {
                note(
                    format == .pdf ? "Under 1 MB · Original text verified" : "Under 1 MB",
                    detail: "\(exactBytes(originalBytes)) → \(exactBytes(contents.data.count))",
                    icon: "checkmark.circle.fill", color: .green
                )
            }
        case .aboveLimit(let bytes):
            note(
                "Could not reach 1 MB",
                detail: sizeLimitDetail(format, bytes: bytes),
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
    }

    private func sizeLimitDetail(_ format: CompressionFile.Format, bytes: Int) -> String {
        if format == .pdf {
            return "The smallest version that retained the original text was \(exactBytes(bytes))."
        }
        return "The smallest \(format.label) within the quality and dimension limits was \(exactBytes(bytes))."
    }

    @ViewBuilder
    private var feedback: some View {
        if let message = model.selectionFeedback {
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        let copies = model.savedURLs
        if model.saveFeedback != nil || !copies.isEmpty {
            HStack {
                if let message = model.saveFeedback {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                if !copies.isEmpty {
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting(copies)
                    }
                    .fixedSize()
                    .disabled(model.isBusy)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Label("Processed on this Mac", systemImage: "lock")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            if model.isWorking {
                Button("Cancel", action: model.cancel)
            } else if model.isBatch {
                if model.canCompress {
                    Button("Compress Files", action: model.compress)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.isSaving)
                }
                if model.canSaveBatch {
                    let saveButton = Button("Save Copies…", action: model.chooseOutputFolder)
                        .disabled(model.isSaving)
                    if model.canCompress {
                        saveButton.buttonStyle(.bordered)
                    } else {
                        saveButton
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            } else if model.items.first?.stage.contents != nil {
                Button("Save Copy…", action: model.save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isSaving)
            } else if model.items.isEmpty || model.canCompress {
                Button("Compress", action: model.compress)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canCompress)
            }
        }
        .controlSize(.large)
        .disabled(model.isSelecting)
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

private struct BatchProgressView: View {
    let progress: CompressionModel.BatchProgress
    let isWorking: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("\(progress.percent)%")
                    .font(.callout.monospacedDigit())
                    .accessibilityHidden(true)
            }
            ProgressView(value: progress.fraction)
                .accessibilityLabel("Batch compression progress")
                .accessibilityValue("\(progress.percent) percent")
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var title: String {
        if isWorking { return "Compressing files…" }
        if progress.remaining > 0 { return "Files remaining" }
        return progress.compressed == progress.total ? "All files compressed" : "Compression finished"
    }

    private var detail: String {
        var parts = ["\(progress.compressed) of \(progress.total) compressed"]
        if progress.failed > 0 { parts.append("\(progress.failed) unsuccessful") }
        if progress.skipped > 0 { parts.append("\(progress.skipped) already under 1 MB") }
        return parts.joined(separator: " · ")
    }
}

func exactBytes(_ bytes: Int) -> String {
    "\(bytes.formatted(.number.locale(Locale(identifier: "en_US")))) bytes"
}

private struct CompressionViewPreview: PreviewProvider {
    static var previews: some View {
        Group {
            CompressionView()
                .previewDisplayName("Empty")
            BatchProgressView(progress: .init(total: 6, compressed: 3), isWorking: true)
                .padding(28)
                .previewDisplayName("Batch Progress")
            BatchProgressView(progress: .init(total: 6, compressed: 5, failed: 1), isWorking: false)
                .padding(28)
                .previewDisplayName("Batch Results")
        }
        .frame(width: 610, height: 500)
    }
}
