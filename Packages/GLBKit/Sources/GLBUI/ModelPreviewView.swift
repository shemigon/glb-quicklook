import AppKit
import GLBFormat
import GLBRender
import SwiftUI

/// The whole preview: scene, controls and status. Hosted by the preview extension and the app.
public struct ModelPreviewView: View {
    let model: PreviewModel
    let recovery: PreviewRecoveryAction?

    public init(model: PreviewModel) {
        self.init(model: model, recovery: nil)
    }

    /// - Parameter recovery: what the host offers when a model needs access to its folder; the
    ///   message says what to do by hand when nil.
    public init(model: PreviewModel, recovery: PreviewRecoveryAction?) {
        self.model = model
        self.recovery = recovery
    }

    public var body: some View {
        let presentation = PreviewPresentation(model.presentationState)
        ZStack {
            Color.previewBackdrop
            switch presentation.content {
            case .nothing:
                EmptyView()
            case .loading:
                LoadingIndicator()
            case .message(let failure):
                FailureMessage(failure: failure, recovery: recovery)
            case .scene:
                if case .loaded(let loaded, let playback) = model.phase {
                    LoadedPreview(model: loaded, playback: playback, presentation: presentation)
                        // One playback controller per load: a new model gets a new scene.
                        .id(ObjectIdentifier(playback))
                }
            }
        }
        .frame(minWidth: 280, minHeight: 200)
    }
}

/// A host's answer to `PreviewFailure.needsFolderAccess`.
public struct PreviewRecoveryAction {
    public let kind: FolderAccessRecovery
    let perform: @MainActor () async -> Bool

    /// - Parameter perform: runs the recovery; returns false when it could not, and the message
    ///   then tells the person what to do by hand.
    public init(_ kind: FolderAccessRecovery, perform: @escaping @MainActor () async -> Bool) {
        self.kind = kind
        self.perform = perform
    }
}

/// The scene with its overlays and the control bar, for one loaded model.
struct LoadedPreview: View {
    let model: LoadedModel
    let playback: PlaybackController
    let presentation: PreviewPresentation

    /// Bumped by Reset View: a new identity rebuilds the scene, and with it the orbit camera; the
    /// clip keeps its position across the rebuild.
    @State private var sceneID = 0

    var body: some View {
        ModelSceneView(model: model, playback: playback)
            .id(sceneID)
            .overlay {
                if let notice = presentation.emptyGeometryNotice {
                    NoticeOverlay(notice: notice)
                }
            }
            .overlay(alignment: .bottom) {
                if presentation.showsControlBar {
                    PreviewControlBar(
                        summary: model.summary, playback: playback, presentation: presentation,
                        resetView: resetView
                    )
                }
            }
    }

    private func resetView() {
        playback.holdPosition()
        sceneID += 1
    }
}

extension Color {
    /// A neutral backdrop per appearance; deliberately not the environment map.
    static let previewBackdrop = Color(nsColor: NSColor(name: "GLBLookPreviewBackdrop") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.17, alpha: 1)
            : NSColor(white: 0.91, alpha: 1)
    })
}
