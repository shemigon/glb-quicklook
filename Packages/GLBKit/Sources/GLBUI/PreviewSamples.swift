#if DEBUG
import Foundation
import GLBFormat
import GLBRender
import RealityKit
import SwiftUI

/// In-memory models for `#Preview`s; nothing here reads a file.
@MainActor
enum PreviewSamples {
    static let url = URL(fileURLWithPath: "/Previews/Box.glb")

    static func box(_ summary: ModelSummary) -> LoadedModel {
        let entity = ModelEntity(
            mesh: .generateBox(size: 1, cornerRadius: 0.05),
            materials: [SimpleMaterial(color: .systemTeal, roughness: 0.4, isMetallic: false)]
        )
        return LoadedModel(
            entity: entity, summary: summary,
            framing: Framing(
                boundsMin: SIMD3(repeating: -0.5), boundsMax: SIMD3(repeating: 0.5)
            )
        )
    }

    static let boxSummary = ModelSummary(
        fileName: "Box.glb", generator: "Previews", meshCount: 1, primitiveCount: 1,
        triangleCount: 12, vertexCount: 24, materialCount: 1, nodeCount: 1
    )

    /// A model whose loader runs `outcome`; the preview starts loading when it appears.
    static func model(_ outcome: @escaping @MainActor () async throws(ModelLoadError) -> LoadedModel) -> PreviewModel {
        PreviewModel(load: { _, _, _ throws(ModelLoadError) in try await outcome() })
    }

    /// Two spin clips on a box, the second one slower.
    static func spinningBox() throws -> (LoadedModel, PlaybackController) {
        let model = box(ModelSummary(
            fileName: "Turntable.glb", meshCount: 1, primitiveCount: 1, triangleCount: 12, vertexCount: 24,
            materialCount: 1, nodeCount: 1, animationNames: ["Spin", "Slow spin"],
            renderNotes: [.extensionApproximated("KHR_materials_sheen")]
        ))
        let animations = try [2.0, 6.0].map { seconds in
            try AnimationResource.generate(with: FromToByAnimation<Transform>(
                from: Transform(), to: Transform(pitch: 0, yaw: .pi, roll: 0),
                duration: seconds, bindTarget: .transform
            ))
        }
        let playback = PlaybackController(
            entity: model.entity, animations: animations, clipNames: model.summary.animationNames,
            autoplay: true
        )
        return (model, playback)
    }
}

/// Starts the preview's load when it appears.
private struct LoadingPreview: View {
    let model: PreviewModel
    var recovery: PreviewRecoveryAction?

    var body: some View {
        ModelPreviewView(model: model, recovery: recovery)
            .task { await model.load(PreviewSamples.url) }
    }
}

#Preview("Loading") {
    LoadingPreview(model: PreviewSamples.model { () throws(ModelLoadError) -> LoadedModel in
        do {
            try await Task.sleep(for: .seconds(3600))
        } catch {
            throw .cancelled
        }
        throw .cancelled
    })
}

#Preview("Needs folder access") {
    LoadingPreview(
        model: PreviewSamples.model { () throws(ModelLoadError) -> LoadedModel in throw .needsFolderAccess },
        recovery: PreviewRecoveryAction(.chooseFolder) { false }
    )
}

#Preview("Failed") {
    LoadingPreview(model: PreviewSamples.model { () throws(ModelLoadError) -> LoadedModel in
        throw .requiresExtension(["KHR_draco_mesh_compression", "EXT_meshopt_compression"])
    })
}

#Preview("No geometry") {
    LoadingPreview(model: PreviewSamples.model { () throws(ModelLoadError) -> LoadedModel in
        PreviewSamples.box(ModelSummary(fileName: "Lights.gltf", nodeCount: 3))
    })
}

#Preview("Loaded") {
    LoadingPreview(model: PreviewSamples.model { () throws(ModelLoadError) -> LoadedModel in
        PreviewSamples.box(PreviewSamples.boxSummary)
    })
}

#Preview("Loaded with animations") {
    if let (model, playback) = try? PreviewSamples.spinningBox() {
        LoadedPreview(
            model: model, playback: playback,
            presentation: PreviewPresentation(.loaded(model.summary, clipCount: playback.clips.count))
        )
        .background(Color.previewBackdrop)
    } else {
        Text("Couldn’t generate the sample animation")
    }
}
#endif
