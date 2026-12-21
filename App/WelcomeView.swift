import SwiftUI

/// What GLBLook does and how to use it: shown on a plain launch.
struct WelcomeView: View {
    let openModel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("GLBLook")
                        .font(.largeTitle.weight(.semibold))
                    Text("Quick Look previews and thumbnails for glTF 3D models.")
                        .foregroundStyle(.secondary)
                }
            }

            step(
                "Preview a model",
                systemImage: "space",
                "Select a .glb or .gltf file in Finder and press Space. Drag to turn the model, scroll to zoom."
            )
            step(
                "If nothing appears",
                systemImage: "puzzlepiece.extension",
                "Open System Settings › General › Login Items. Under Extensions, click ⓘ next to GLBLook and turn on both Quick Look extensions."
            )
            step(
                "Models with separate files",
                systemImage: "folder",
                "A .gltf that keeps its textures in other files opens here, where you can allow access to its folder."
            )

            HStack {
                Spacer()
                Button("Open a Model…", action: openModel)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(28)
        .frame(width: 480)
    }

    private func step(_ title: String, systemImage: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
        }
    }
}

#Preview {
    WelcomeView(openModel: {})
}
