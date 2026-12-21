import AppKit
import SwiftUI

/// GLBLook's app: a welcome window on a plain launch and one preview window per opened model.
/// Windows are AppKit-managed (`AppDelegate`); SwiftUI supplies the menus and the window content.
@main
struct GLBLookApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        // No window scene: the delegate opens each window, so a launch that opens files shows
        // only those files.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About GLBLook") { appDelegate.showAboutPanel() }
            }
            CommandGroup(replacing: .appSettings) {}
            CommandGroup(replacing: .newItem) {
                Button("Open…") { appDelegate.showOpenPanel() }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .help) {
                Button("GLBLook Help") { appDelegate.showWelcomeWindow() }
            }
        }
    }
}
