import SwiftUI

@main
struct PressMiniApp: App {
    var body: some Scene {
        WindowGroup("PressMini PDF") {
            CompressionView()
                .frame(minWidth: 530, minHeight: 470)
        }
        .defaultSize(width: 610, height: 500)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
