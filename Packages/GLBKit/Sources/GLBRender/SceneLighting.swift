import Foundation
import GLBFormat
import ImageIO
import RealityKit

/// The studio lighting every render uses: image-based light from the bundled CC0 HDR
/// (`Environment/studio_small_09_1k.hdr`), and a directional key + fill pair as the fallback
/// when the environment cannot be created.
@MainActor
public enum SceneLighting {
    /// The studio environment, created once per process on first use; `nil` (logged once) when
    /// the HDR cannot be read or RealityKit rejects it — callers then add `makeFallbackLights()`.
    public static func studioEnvironment() async -> EnvironmentResource? {
        await studioEnvironmentTask.value
    }

    /// A key and a fill directional light, aimed at the origin from the upper front, for scenes
    /// without image-based light.
    public static func makeFallbackLights() -> Entity {
        let rig = Entity()
        rig.name = "FallbackLights"
        let key = Entity()
        key.components.set(DirectionalLightComponent(color: .white, intensity: 3000))
        key.look(at: .zero, from: SIMD3(1, 2, 2), relativeTo: nil)
        let fill = Entity()
        fill.components.set(DirectionalLightComponent(color: .white, intensity: 1000))
        fill.look(at: .zero, from: SIMD3(-2, 1, 1), relativeTo: nil)
        rig.addChild(key)
        rig.addChild(fill)
        return rig
    }

    /// A process-lifetime handle: started on first access, never reassigned; every caller awaits
    /// the same load.
    private static let studioEnvironmentTask = Task { @MainActor in await loadStudioEnvironment() }

    private static let log = Log.logger("SceneLighting")

    private static func loadStudioEnvironment() async -> EnvironmentResource? {
        guard let url = Bundle.module.url(
            forResource: "studio_small_09_1k", withExtension: "hdr", subdirectory: "Environment"
        ) else {
            log.error("IBL unavailable, using directional lights: studio HDR missing from the bundle")
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            log.error("IBL unavailable, using directional lights: ImageIO could not decode the studio HDR")
            return nil
        }
        do {
            return try await EnvironmentResource(equirectangular: image, withName: "studio_small_09")
        } catch {
            log.error("IBL unavailable, using directional lights: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
