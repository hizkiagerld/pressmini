import SwiftUI

struct CompressionStatusView: View {
    let item: CompressionItem

    @ViewBuilder
    var body: some View {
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
