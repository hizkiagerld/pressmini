import SwiftUI

struct BatchProgressView: View {
    let progress: BatchProgress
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
