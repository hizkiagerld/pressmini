import SwiftUI

struct FilePickerView: View {
    @ObservedObject var model: CompressionViewModel

    var body: some View {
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
}
