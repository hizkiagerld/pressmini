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
            do {
                let summary = try await FinderCompression.run(
                    urls, engine: engine, unavailable: UserDefaults.standard.integer(forKey: "PressMiniUnavailableFiles")
                ) { warning in
                    self.showWarning(warning.title, detail: warning.detail)
                }
                if summary.hasFailures {
                    showWarning(summary.message, detail: summary.detail)
                }
            } catch {
                showWarning(error.localizedDescription)
            }
        }
    }

    private func showWarning(_ title: String, detail: String = "") {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.window.level = .floating
        alert.runModal()
    }
}
