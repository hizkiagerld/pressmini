import AppKit
import UniformTypeIdentifiers

@objc(PressMiniActionRequestHandler)
final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let request = ActionCompletion(context: context)
        let attachments = context.inputItems.flatMap { item in
            (item as? NSExtensionItem)?.attachments ?? []
        }
        guard attachments.count == 1, let provider = attachments.first,
              let type = provider.registeredTypeIdentifiers.first(where: { $0 == UTType.fileURL.identifier })
                ?? provider.registeredTypeIdentifiers.first(where: Self.supports) else {
            request.finish(ActionError.invalidSelection)
            return
        }

        let worker = Bundle(for: ActionRequestHandler.self).bundleURL
            .deletingLastPathComponent() // PlugIns
            .deletingLastPathComponent() // App's Contents
            .appendingPathComponent("Helpers/PressMini Finder Worker.app", isDirectory: true)

        provider.loadItem(forTypeIdentifier: type, options: nil) { item, error in
            if let error {
                request.finish(error)
                return
            }
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url, let source = CompressionFile(url) else {
                request.finish(ActionError.invalidSelection)
                return
            }

            let accessing = url.startAccessingSecurityScopedResource()
            if let size = source.size, size > source.format.inputByteLimit {
                if accessing { url.stopAccessingSecurityScopedResource() }
                request.finish(CompressionFile.InputError.inputTooLarge(source.format))
                return
            }

            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            configuration.createsNewApplicationInstance = true
            NSWorkspace.shared.open([url], withApplicationAt: worker, configuration: configuration) { _, error in
                if accessing { url.stopAccessingSecurityScopedResource() }
                request.finish(error)
            }
        }
    }

    private static func supports(_ identifier: String) -> Bool {
        guard let type = UTType(identifier) else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .jpeg)
    }

    private enum ActionError: LocalizedError {
        case invalidSelection

        var errorDescription: String? { "Select one PDF, JPG, or JPEG file." }
    }
}

// The asynchronous callbacks own the request after beginRequest returns.
private struct ActionCompletion: @unchecked Sendable {
    let context: NSExtensionContext

    func finish(_ error: Error?) {
        if let error {
            let failure = NSError(
                domain: "local.pressmini.pdf.action-extension", code: (error as NSError).code,
                userInfo: [NSLocalizedDescriptionKey: error.localizedDescription]
            )
            context.cancelRequest(withError: failure)
        } else {
            context.completeRequest(returningItems: nil)
        }
    }
}
