import AppKit
import SwiftUI

struct CompressionView: View {
    @StateObject var model = CompressionModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            filePicker
            if model.isBatch {
                batchList
            } else {
                if let item = model.items.first {
                    status(for: item)
                }
                Spacer(minLength: 0)
            }
            feedback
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
                Text(pickerDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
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
        .dropDestination(for: URL.self) { urls, _ in
            model.select(urls)
        } isTargeted: { model.isDropTarget = $0 && !model.isBusy }
    }

    private var pickerIcon: String {
        if model.isBatch { return "doc.on.doc" }
        switch model.items.first?.file.format {
        case .pdf: return "doc.fill"
        case .jpeg: return "photo"
        case nil: return "tray.and.arrow.down"
        }
    }

    private var pickerTitle: String {
        if model.isBatch { return "\(model.items.count) files selected" }
        return model.items.first?.file.url.lastPathComponent ?? "Drop PDFs or JPEGs here"
    }

    private var pickerDetail: String {
        if model.isWorking && model.isBatch {
            return "\(model.completedCount) of \(model.items.count) files checked"
        }
        if model.isBatch { return "Target: under 1 MB per file" }
        guard let item = model.items.first else { return "Select one or more files" }
        return item.size.map(exactBytes) ?? item.file.format.label
    }

    private var batchList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(model.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.file.url.lastPathComponent)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(item.file.url.path)
                        status(for: item)
                        if let destination = item.savedURL {
                            Label("Saved \(destination.lastPathComponent)", systemImage: "checkmark")
                                .foregroundStyle(.secondary)
                                .help(destination.path)
                        } else if let error = item.saveError {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                                .textSelection(.enabled)
                        }
                    }
                    .font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 8)
        }
        .accessibilityLabel("Selected files and results")
    }

    @ViewBuilder
    private func status(for item: CompressionModel.Item) -> some View {
        let isJPEG = item.file.format == .jpeg
        switch item.stage {
        case .ready:
            if model.isBatch {
                Text("Ready to compress")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .working:
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(isJPEG ? "Compressing JPEG…" : "Compressing images and checking text…")
                    .font(.callout)
            }
        case .alreadySmall(let bytes):
            note(
                "Already under 1 MB",
                detail: isJPEG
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
        case .compressed(let contents, let originalBytes, let jpegPreview):
            if let jpegPreview {
                JPEGResultView(jpeg: jpegPreview)
            } else {
                note(
                    isJPEG ? "Under 1 MB" : "Under 1 MB · Original text verified",
                    detail: "\(exactBytes(originalBytes)) → \(exactBytes(contents.data.count))",
                    icon: "checkmark.circle.fill", color: .green
                )
            }
        case .aboveLimit(let bytes):
            note(
                "Could not reach 1 MB",
                detail: isJPEG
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
    }

    @ViewBuilder
    private var feedback: some View {
        ForEach([model.selectionFeedback, model.saveFeedback].compactMap { $0 }, id: \.self) { message in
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

private struct CompressionViewPreview: PreviewProvider {
    static var previews: some View {
        Group {
            CompressionView()
                .previewDisplayName("Empty")
            CompressionView(model: batch)
                .previewDisplayName("Multiple Files")
        }
        .frame(width: 610, height: 500)
    }

    private static var batch: CompressionModel {
        let model = CompressionModel()
        model.select([
            URL(fileURLWithPath: "/Documents/Report.pdf"),
            URL(fileURLWithPath: "/Pictures/Photo.jpg")
        ])
        return model
    }
}
