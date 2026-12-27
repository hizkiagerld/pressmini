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
            guard let source = CompressionFile(url) else { continue }
            // For batches the worker reports size errors alongside other per-file failures.
            if attachments.count == 1, let size = source.size, size > source.format.inputByteLimit {
                throw CompressionFile.InputError.inputTooLarge(source.format)
            }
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
        guard let type = types.first(where: { $0 == UTType.fileURL.identifier })
            ?? types.first(where: supports) else { return nil }
        return await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                continuation.resume(returning: url)
            }
        }
    }

    private static func supports(_ identifier: String) -> Bool {
        guard let type = UTType(identifier) else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .jpeg)
    }

    private enum ActionError: LocalizedError {
        case invalidSelection
        case tooManyFiles

        var errorDescription: String? {
            switch self {
            case .invalidSelection: "Select one or more available PDF, JPG, or JPEG files."
            case .tooManyFiles: CompressionBatch.limitMessage
            }
        }
    }
}
