import AppKit
import GLBFormat
import SwiftUI
import UniformTypeIdentifiers

/// Receives every model the system asks GLBLook to open — Finder double-click, Open With, a drop
/// on the Dock icon, File › Open… — through `application(_:open:)`, and owns one window per model.
///
/// AppKit delivers launch-time files to `application(_:open:)` before
/// `applicationDidFinishLaunching`, so the welcome window shows only when nothing was opened.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var modelWindows: [URL: ModelWindowController] = [:]
    private var welcomeWindow: NSWindow?
    private let log = Log.logger("App")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if modelWindows.isEmpty {
            showWelcomeWindow()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        for url in urls {
            open(url)
        }
        welcomeWindow?.close()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            showWelcomeWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: Actions

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.modelTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose a .glb or .gltf model to preview."
        guard panel.runModal() == .OK else { return }
        application(NSApp, open: panel.urls)
    }

    func showWelcomeWindow() {
        if let welcomeWindow {
            welcomeWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentViewController: NSHostingController(
            rootView: WelcomeView(openModel: { [weak self] in self?.showOpenPanel() })
        ))
        window.title = "Welcome to GLBLook"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        welcomeWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    func showAboutPanel() {
        let credits = NSAttributedString(
            string: thirdPartyNotices(),
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    /// The bundled THIRD-PARTY-NOTICES.md, whose licences require their text to ship with the app.
    private func thirdPartyNotices() -> String {
        let fallback = "GLBLook includes open-source components. Their licenses are in THIRD-PARTY-NOTICES.md."
        guard let url = Bundle.main.url(forResource: "THIRD-PARTY-NOTICES", withExtension: "md") else {
            log.error("THIRD-PARTY-NOTICES.md is missing from the app bundle")
            return fallback
        }
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            log.error("Cannot read the bundled THIRD-PARTY-NOTICES.md: \(String(describing: error), privacy: .public)")
            return fallback
        }
    }

    // MARK: Model windows

    private func open(_ url: URL) {
        let url = url.standardizedFileURL
        if let existing = modelWindows[url] {
            existing.showWindow(nil)
            return
        }
        let controller = ModelWindowController(url: url) { [weak self] in
            self?.modelWindows[url] = nil
        }
        modelWindows[url] = controller
        controller.showWindow(nil)
    }

    private static let modelTypes: [UTType] = [
        UTType("org.khronos.glb"), UTType("org.khronos.gltf"),
    ].compactMap { $0 }
}
