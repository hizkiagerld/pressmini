import AppKit
import SwiftUI

@MainActor
final class FinderProgressPanel {
    private let panel = NSPanel(
        contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
        backing: .buffered, defer: true
    )
    private let content: NSHostingView<FinderProgressView>
    private let filename: String?

    init(progress: FinderCompression.Progress, filename: String?) {
        self.filename = filename
        content = NSHostingView(rootView: FinderProgressView(progress: progress, filename: filename))
        content.safeAreaRegions = []
        panel.title = "PressMini"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        panel.center()
        panel.orderFrontRegardless()
    }

    func update(_ progress: FinderCompression.Progress) {
        content.rootView = FinderProgressView(progress: progress, filename: filename)
    }

    func dismiss() async {
        // Leave the final count visible briefly, even for an instant copy.
        try? await Task.sleep(for: .milliseconds(550))
        panel.orderOut(nil)
    }
}

private struct FinderProgressView: View {
    let progress: FinderCompression.Progress
    let filename: String?

    private var title: String {
        if !progress.isFinished { return "Compressing with PressMini…" }
        if progress.saved == 0 { return "No copies saved" }
        return progress.saved == 1 ? "1 copy saved" : "\(progress.saved) copies saved"
    }

    private var detail: String {
        if let filename { return filename }
        var parts = ["\(progress.saved) of \(progress.total) saved"]
        if progress.failed > 0 { parts.append("\(progress.failed) failed") }
        if progress.skipped > 0 { parts.append("\(progress.skipped) skipped") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                if progress.isFinished {
                    let complete = progress.saved == progress.total
                    Image(systemName: complete ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(complete ? Color.green : Color.orange)
                        .font(.system(size: 16))
                } else {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                }
                Text(title).font(.headline)
                Spacer()
                Text("\(progress.percent)%").font(.headline.monospacedDigit())
                    .accessibilityLabel("\(progress.percent) percent saved")
            }
            .frame(height: 20)
            // The engine reports verified copies, not intermediate bytes.
            if progress.total == 1 && !progress.isFinished {
                ProgressView().progressViewStyle(.linear)
                    .accessibilityLabel("Compressing file")
            } else {
                ProgressView(value: Double(progress.saved), total: Double(progress.total))
                    .accessibilityLabel("Copies saved")
            }
            Text(detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(20)
        .frame(width: 360)
    }
}
