import AppKit
import UniformTypeIdentifiers

@objc(PressMiniActionRequestHandler)
final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let request = ActionRequest(context: context)
        Task { @MainActor in
            do {
                try await request.openSelection()
                request.context.completeRequest(returningItems: nil)
            } catch {
                let failure = NSError(
                    domain: "local.pressmini.pdf.action-extension", code: (error as NSError).code,
                    userInfo: [NSLocalizedDescriptionKey: error.localizedDescription]
                )
                request.context.cancelRequest(withError: failure)
            }
        }
    }
}

// Once handed off by beginRequest, only the main actor accesses the extension context.
private struct ActionRequest: @unchecked Sendable {
    let context: NSExtensionContext

    @MainActor
    func openSelection() async throws {
        let attachments = context.inputItems.flatMap { item in
            (item as? NSExtensionItem)?.attachments ?? []
        }
        guard attachments.count <= CompressionBatch.maximumFileCount else {
            throw ActionError.tooManyFiles
        }

        var urls: [URL] = []
        var scoped: [URL] = []
        defer { for url in scoped { url.stopAccessingSecurityScopedResource() } }

        for provider in attachments {
            guard let url = await Self.loadURL(from: provider), url.isFileURL else { continue }
            if url.startAccessingSecurityScopedResource() { scoped.append(url) }
            guard CompressionFile(url) != nil else { continue }
            urls.append(url)
        }
        guard !urls.isEmpty else { throw ActionError.invalidSelection }

        let worker = Bundle(for: ActionRequestHandler.self).bundleURL
            .deletingLastPathComponent() // PlugIns
            .deletingLastPathComponent() // App's Contents
            .appendingPathComponent("Helpers/PressMini Finder Worker.app", isDirectory: true)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = true
        if urls.count < attachments.count {
            configuration.arguments = ["-PressMiniUnavailableFiles", String(attachments.count - urls.count)]
        }
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: worker, configuration: configuration)
    }

    @MainActor
    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        let types = provider.registeredTypeIdentifiers
        let fileURL = UTType.fileURL.identifier
        let candidates = types.filter { $0 == fileURL } + types.filter(supports)
        for type in candidates {
            let url: URL? = await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                    if let url = item as? URL {
                        continuation.resume(returning: url)
                    } else if type == fileURL, let data = item as? Data {
                        continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            if let url, url.isFileURL { return url }
        }
        return nil
    }

    private static func supports(_ identifier: String) -> Bool {
        guard let type = UTType(identifier) else { return false }
        return CompressionFile.Format.contentTypes.contains { type.conforms(to: $0) }
    }

    private enum ActionError: LocalizedError {
        case invalidSelection
        case tooManyFiles

        var errorDescription: String? {
            switch self {
            case .invalidSelection: "Select one or more available PDF, JPG, JPEG, or PNG files."
            case .tooManyFiles: CompressionBatch.limitMessage
            }
        }
    }
}
