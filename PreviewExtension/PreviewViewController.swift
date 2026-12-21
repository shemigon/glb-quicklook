import AppKit
import GLBFormat
import GLBUI
import Quartz
import SwiftUI

/// The Quick Look preview: hosts `ModelPreviewView` and starts the load without waiting for it,
/// so Quick Look shows the spinner and stays responsive while a large model converts.
///
/// It offers no folder-access recovery: Quick Look's sandbox refuses Launch Services ("missing
/// (allow lsopen)", seen 2026-12-21), so the extension can't open the file in GLBLook, and the
/// message tells the person how to do it instead.
final class PreviewViewController: NSViewController, QLPreviewingController {
    private let session = PreviewSession(model: PreviewModel(limits: .preview))

    override func loadView() {
        view = NSHostingView(rootView: ModelPreviewView(model: session.model))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        session.load(url)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        session.resume()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        session.cancel()
    }
}
