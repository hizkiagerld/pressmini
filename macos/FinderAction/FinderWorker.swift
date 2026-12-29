import AppKit
import AudioToolbox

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
                var panel: FinderProgressPanel?
                let summary = try await FinderCompression.run(
                    urls, engine: engine, unavailable: UserDefaults.standard.integer(forKey: "PressMiniUnavailableFiles"),
                    onProgress: { progress in
                        if let panel {
                            panel.update(progress)
                        } else {
                            let filename = progress.total == 1 ? urls.first?.lastPathComponent : nil
                            panel = FinderProgressPanel(progress: progress, filename: filename)
                        }
                    }
                ) { warning in
                    self.showWarning(warning.title, detail: warning.detail)
                }
                await panel?.dismiss()
                if !summary.savedURLs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(summary.savedURLs)
                    await Self.playCopySound()
                }
                if summary.hasFailures {
                    showWarning(summary.message, detail: summary.detail)
                }
            } catch {
                showWarning(error.localizedDescription)
            }
        }
    }

    private nonisolated static func playCopySound() async {
        let url = URL(fileURLWithPath: "/System/Library/Sounds/Tink.aiff")
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == noErr else { return }
        defer { AudioServicesDisposeSystemSoundID(id) }
        // Let the system respect the UI sound setting and finish before the worker exits.
        await withCheckedContinuation { continuation in
            AudioServicesPlaySystemSoundWithCompletion(id) { continuation.resume() }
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
