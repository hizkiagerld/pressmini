import AppKit
import UniformTypeIdentifiers

@MainActor
protocol FilePicking {
    func chooseFiles() async -> [URL]
    func saveDestination(for source: CompressionFile) async -> URL?
    func chooseOutputFolder(in initialDirectory: URL?) async -> URL?
}

@MainActor
final class FilePickerService: FilePicking {
    private let pickerDelegate = CompressionPickerDelegate()

    func chooseFiles() async -> [URL] {
        let panel = NSOpenPanel()
        panel.title = "Choose Files or Folders"
        panel.message = "PDFs, JPEGs, and PNGs under 1 MB are unavailable."
        panel.prompt = "Choose"
        panel.allowedContentTypes = CompressionFile.Format.contentTypes
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.delegate = pickerDelegate
        return await confirm(panel, in: NSApp.keyWindow ?? NSApp.mainWindow) ? panel.urls : []
    }

    func saveDestination(for source: CompressionFile) async -> URL? {
        let panel = NSSavePanel()
        panel.title = "Save a \(source.format.label) copy"
        panel.prompt = "Save"
        panel.allowedContentTypes = [source.format.contentType]
        panel.directoryURL = source.url.deletingLastPathComponent()
        panel.nameFieldStringValue = await Task.detached(priority: .userInitiated) {
            FileStorageService.suggestedCopyName(for: source)
        }.value
        return await confirm(panel, in: NSApp.keyWindow) ? panel.url : nil
    }

    func chooseOutputFolder(in initialDirectory: URL?) async -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder for compressed copies"
        panel.prompt = "Save Copies"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = initialDirectory
        return await confirm(panel, in: NSApp.keyWindow) ? panel.url : nil
    }

    private func confirm(_ panel: NSSavePanel, in window: NSWindow?) async -> Bool {
        if let window { return await panel.beginSheetModal(for: window) == .OK }
        return await panel.begin() == .OK
    }
}

@MainActor
private final class CompressionPickerDelegate: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        FileSelectionService.canChoose(url)
    }
}
