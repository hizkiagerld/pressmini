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
        .alert("Ubah halaman menjadi gambar?", isPresented: $model.confirmsImageMode) {
            Button("Batal", role: .cancel) {}
            Button("Lanjutkan") { model.compress(imageMode: true) }
        } message: {
            Text("Teks kecil bisa kurang tajam. Teks pada salinan tidak bisa diseleksi atau dicari, dan tautan tidak bisa diklik.")
        }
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
                Text("Kompres PDF")
                    .font(.system(size: 29, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Siapkan PDF untuk batas unggah 1 MB.")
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
                Text(model.source?.lastPathComponent ?? "Seret satu PDF ke sini")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.source?.lastPathComponent ?? "Seret satu PDF ke sini")
                Text(model.fileDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(model.source == nil ? "Pilih PDF…" : "Ganti PDF…", action: model.chooseFile)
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
        case .working(let imageMode):
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(imageMode ? "Mencoba beberapa tingkat kualitas…" : "Mengoptimalkan PDF…")
                    .font(.callout)
            }
        case .alreadySmall(let bytes):
            note("PDF sudah di bawah 1 MB", detail: "Berkas asli berukuran \(exactBytes(bytes)) dan siap diunggah.", icon: "checkmark.circle.fill", color: .green)
        case .offerImageMode:
            note(
                "Ukuran belum di bawah batas",
                detail: "Coba ubah halaman menjadi gambar agar ukuran bisa ditekan lebih jauh.",
                icon: "doc.text.image", color: .orange
            )
        case .result(let pdf):
            note(
                "Hasil di bawah 1 MB",
                detail: "\(exactBytes(pdf.originalBytes)) → \(exactBytes(pdf.data.count))"
                    + (pdf.isImageOnly ? "  ·  Halaman berupa gambar" : ""),
                icon: "checkmark.circle.fill", color: .green
            )
        case .aboveLimit(let bytes):
            note(
                "Target belum tercapai",
                detail: "Ukuran terkecil yang terukur \(exactBytes(bytes)).",
                icon: "exclamationmark.circle.fill", color: .orange
            )
        case .failed(let message):
            note("PDF belum bisa diproses", detail: message, icon: "exclamationmark.circle.fill", color: .orange)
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
            Label("Diproses di Mac ini", systemImage: "lock")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            switch model.stage {
            case .working:
                Button("Batalkan", action: model.cancel)
            case .offerImageMode:
                Button("Coba kompresi gambar…") { model.confirmsImageMode = true }
                    .buttonStyle(.borderedProminent)
            case .result(let pdf):
                Button("Simpan salinan…") { model.save(pdf) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            case .ready:
                Button("Kompres") { model.compress() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.source == nil)
            case .alreadySmall, .aboveLimit, .failed:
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
    "\(bytes.formatted(.number.locale(Locale(identifier: "id_ID")))) byte"
}

@MainActor
private final class CompressionModel: ObservableObject {
    enum Stage {
        case ready
        case working(imageMode: Bool)
        case alreadySmall(Int)
        case offerImageMode
        case result(CompressedPDF)
        case aboveLimit(Int)
        case failed(String)
    }

    @Published private(set) var source: URL?
    @Published private(set) var stage = Stage.ready
    @Published private(set) var saveFeedback: String?
    @Published var isDropTarget = false
    @Published var confirmsImageMode = false
    @Published private var job: Task<Void, Never>?

    var isWorking: Bool { job != nil }

    var fileDetail: String {
        guard let source else { return "PDF saja · satu berkas per proses" }
        guard let size = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return "Dokumen PDF" }
        return exactBytes(size)
    }

    func chooseFile() {
        let panel = NSOpenPanel()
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

    func compress(imageMode: Bool = false) {
        guard let source, job == nil else { return }
        stage = .working(imageMode: imageMode)
        saveFeedback = nil
        let worker = Task.detached(priority: .userInitiated) {
            try PDFCompressor.compress(source, imageMode: imageMode)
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
                case .offerImageMode: stage = .offerImageMode
                case .aboveLimit(let bytes): stage = .aboveLimit(bytes)
                }
            } catch is CancellationError {
                stage = imageMode ? .offerImageMode : .ready
            } catch {
                stage = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        job?.cancel()
    }

    func save(_ pdf: CompressedPDF) {
        guard let source else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = source.deletingLastPathComponent()
        panel.nameFieldStringValue = "\(source.deletingPathExtension().lastPathComponent)-di-bawah-1MB.pdf"
        if panel.runModal() == .OK, let destination = panel.url {
            do {
                try PDFCompressor.save(pdf, to: destination, source: source)
                saveFeedback = "Salinan tersimpan sebagai \(destination.lastPathComponent)."
            } catch {
                saveFeedback = "Gagal menyimpan. \(error.localizedDescription)"
            }
        }
    }
}

private struct CompressionViewPreview: PreviewProvider {
    static var previews: some View {
        CompressionView().frame(width: 610, height: 500)
    }
}
