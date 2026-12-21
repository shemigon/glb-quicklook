import SwiftUI

/// The whole preview: scene, controls and status. Hosted by the preview extension and the app.
public struct ModelPreviewView: View {
    let model: PreviewModel

    public init(model: PreviewModel) {
        self.model = model
    }

    public var body: some View {
        Text(verbatim: "C0 stub: W4")
    }
}
