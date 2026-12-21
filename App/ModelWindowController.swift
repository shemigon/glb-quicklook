import AppKit
import GLBFormat
import GLBUI
import SwiftUI

/// One model's window: owns its preview and the load, which closing the window cancels.
@MainActor
final class ModelWindowController: NSWindowController, NSWindowDelegate {
    private let url: URL
    private let session = PreviewSession(model: PreviewModel(limits: .preview))
    private let onClose: () -> Void
    private let log = Log.logger("App")

    init(url: URL, onClose: @escaping () -> Void) {
        self.url = url
        self.onClose = onClose
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        window.setTitleWithRepresentedFilename(url.path)
        window.contentMinSize = NSSize(width: 320, height: 260)
        super.init(window: window)
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: ModelPreviewView(
            model: session.model,
            recovery: PreviewRecoveryAction(.chooseFolder) { [weak self] in
                await self?.chooseFolder() ?? false
            }
        ))
        window.setContentSize(NSSize(width: 720, height: 540))
        window.center()
        session.load(url)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func windowWillClose(_ notification: Notification) {
        session.cancel()
        onClose()
    }

    /// Asks for the folder that holds the model, then reloads with access to it. Returns false
    /// when the chosen folder doesn't hold the model; cancelling the panel changes nothing.
    private func chooseFolder() async -> Bool {
        guard let window else { return false }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = url.deletingLastPathComponent()
        panel.message = "GLBLook needs read access to the folder that contains “\(url.lastPathComponent)” to load its textures and buffers."
        panel.prompt = "Allow"

        guard await panel.beginSheetModal(for: window) == .OK, let folder = panel.url else { return true }
        guard FolderGrant.folder(folder, contains: url) else {
            log.info("Folder grant rejected: \(folder.path, privacy: .private) does not contain \(self.url.lastPathComponent, privacy: .private)")
            return false
        }
        // The panel's grant lasts until GLBLook quits; nothing is stored, so the next window asks again.
        session.load(url, folderAccess: folder)
        return true
    }
}
