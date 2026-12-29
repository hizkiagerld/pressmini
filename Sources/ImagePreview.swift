import SwiftUI

// Use the property wrapper when building with Command Line Tools alone.
private typealias PreviewState<Value> = SwiftUI.State<Value>

struct ImageResultView: View {
    let format: CompressionFile.Format
    let image: CGImage
    let originalBytes: Int
    let bytes: Int
    @PreviewState private var showsPreview = false

    var body: some View {
        HStack(spacing: 16) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .frame(width: 116, height: 108)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text("Under 1 MB")
                    .font(.headline)
                Text("\(exactBytes(originalBytes)) → \(exactBytes(bytes))")
                    .font(.callout)
                Text("\(image.width.formatted(.number.grouping(.never))) × \(image.height.formatted(.number.grouping(.never))) px")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Preview \(format.label)…") { showsPreview = true }
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        .sheet(isPresented: $showsPreview) {
            ImagePreviewSheet(format: format, image: image)
        }
    }
}

private struct ImagePreviewSheet: View {
    private enum Zoom: Int {
        case fit = 0
        case actualSize = 1
        case doubleSize = 2
    }

    let format: CompressionFile.Format
    let image: CGImage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @PreviewState private var zoom = Zoom.fit

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Compressed \(format.label)").font(.headline)
                Spacer()
                Picker("Zoom", selection: $zoom) {
                    Text("Fit").tag(Zoom.fit)
                    Text("100%").tag(Zoom.actualSize)
                    Text("200%").tag(Zoom.doubleSize)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Group {
                if zoom == .fit {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Image(decorative: image, scale: displayScale / CGFloat(zoom.rawValue))
                            .fixedSize()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor))
            .accessibilityLabel("Compressed \(format.label) preview")
        }
        .padding(20)
        .frame(minWidth: 510, idealWidth: 620, minHeight: 400, idealHeight: 520)
    }
}
