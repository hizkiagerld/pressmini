import AppKit

@main
@MainActor
final class FinderWorker: NSObject, NSApplicationDelegate {
    static func main() {
        let application = NSApplication.shared
        let worker = FinderWorker()
        application.delegate = worker
        withExtendedLifetime(worker) { application.run() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task {
            defer { application.terminate(nil) }
            let engine = Bundle.main.bundleURL
                .deletingLastPathComponent() // Helpers
                .deletingLastPathComponent() // App's Contents
                .appendingPathComponent("Resources/Engine", isDirectory: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            do {
                let summary = try await FinderCompression.run(
                    urls, engine: engine, unavailable: UserDefaults.standard.integer(forKey: "PressMiniUnavailableFiles")
                )
                guard summary.hasFailures else { return }
                alert.messageText = summary.message
                alert.informativeText = summary.detail
            } catch {
                alert.messageText = error.localizedDescription
            }
            application.activate()
            alert.runModal()
        }
    }
}
