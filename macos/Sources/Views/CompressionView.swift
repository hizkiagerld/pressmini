import AppKit
import SwiftUI

struct CompressionView: View {
    @StateObject private var model = CompressionViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            FilePickerView(model: model)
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
                    CompressionStatusView(item: item)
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
