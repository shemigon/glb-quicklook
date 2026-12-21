import GLBFormat
import GLBRender
import RealityKit
import SwiftUI

/// The model in a `RealityView` the person orbits with the pointer, lit by the studio
/// environment and framed from `LoadedModel.framing`.
struct ModelSceneView: View {
    let model: LoadedModel
    let playback: PlaybackController

    var body: some View {
        RealityView { content in
            // Lighting first, so the model's first frame is lit.
            let environment = await SceneLighting.studioEnvironment()

            // A root per build: when Reset View rebuilds the scene, the model moves to the new
            // root and leaving the old scene takes only the old root with it.
            // The root moves the model's bounds centre to the origin, where the camera looks.
            let root = Entity()
            root.position = -model.framing.target
            root.addChild(model.entity)
            if let environment {
                let light = Entity()
                light.components.set(ImageBasedLightComponent(source: .single(environment)))
                content.add(light)
                Self.receiveLight(from: light, in: root)
            } else {
                content.add(SceneLighting.makeFallbackLights())
            }
            content.add(root)
            // No `cameraTarget`: with one set, the orbit control re-places this camera far
            // too close (probed 2026-12-21, macOS 27.2); without it, it orbits this camera.
            content.add(Self.camera(for: model.framing))
            playback.restartIfStopped()
        }
        .realityViewCameraControls(.orbit)
        .backgroundStyle(Color.previewBackdrop)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("3D model, \(model.summary.fileName)")
        .accessibilityValue(PreviewPresentation.accessibilitySummary(of: model.summary))
        .accessibilityAddTraits(.isImage)
    }

    /// How much farther back than a tight fit the preview camera sits, so the model clears the
    /// control bar. `Framing.far` leaves room for it.
    private static let framingMargin: Float = 1.2

    private static func camera(for framing: Framing) -> Entity {
        let camera = Entity()
        camera.components.set(PerspectiveCameraComponent(
            near: framing.near, far: framing.far,
            fieldOfViewInDegrees: Framing.verticalFieldOfViewDegrees
        ))
        // The scene is centred on the origin (see the root's position).
        let eye = (framing.eye - framing.target) * framingMargin
        camera.look(at: .zero, from: eye, relativeTo: nil)
        return camera
    }

    private static func receiveLight(from light: Entity, in entity: Entity) {
        entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
        for child in entity.children {
            receiveLight(from: light, in: child)
        }
    }
}
