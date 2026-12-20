import AppKit
import UniformTypeIdentifiers

@objc(PressMiniActionRequestHandler)
final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let attachments = context.inputItems.flatMap { item in
            (item as? NSExtensionItem)?.attachments ?? []
        }
        guard attachments.count == 1, let provider = attachments.first,
              let type = provider.registeredTypeIdentifiers.first(where: { $0 == UTType.fileURL.identifier })
                ?? provider.registeredTypeIdentifiers.first(where: Self.supports) else {
            context.cancelRequest(withError: ActionError.invalidSelection)
            return
        }

        let application = Bundle.main.bundleURL
            .deletingLastPathComponent() // PlugIns
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // PressMini PDF.app

        let request = ActionCompletion(context: context)
        provider.loadItem(forTypeIdentifier: type, options: nil) { item, error in
            if let error {
                request.finish(error)
                return
            }
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url, CompressionFile(url) != nil else {
                request.finish(ActionError.invalidSelection)
                return
            }

            // Forward Finder's selected URL to the app while its access is active.
            let accessing = url.startAccessingSecurityScopedResource()
            NSWorkspace.shared.open([url], withApplicationAt: application, configuration: .init()) { _, error in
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
            context.cancelRequest(withError: error)
        } else {
            context.completeRequest(returningItems: nil)
        }
    }
}
