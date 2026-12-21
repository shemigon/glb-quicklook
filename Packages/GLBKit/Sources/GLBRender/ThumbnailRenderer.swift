import CoreGraphics
import Foundation
import GLBFormat
import Metal
import RealityKit
import Synchronization

public enum ThumbnailError: Error, Equatable, Sendable {
    case load(ModelLoadError)
    case renderFailed(String)
    case timedOut
}

/// Renders a `LoadedModel` offscreen to an image.
public enum ThumbnailRenderer {
    /// Pixels per side at most; larger requests are scaled down, keeping their aspect ratio.
    public static let maxPixelsPerSide = 1024

    /// Renders a clone of `model.entity` (the caller's entity is untouched) from `model.framing`,
    /// lit by `SceneLighting`, on a transparent background, at `size × scale` pixels.
    @MainActor
    public static func render(
        _ model: LoadedModel, size: CGSize, scale: CGFloat
    ) async throws(ThumbnailError) -> CGImage {
        let camera = CameraPlacement(
            eye: model.framing.eye, target: model.framing.target,
            near: model.framing.near, far: model.framing.far
        )
        return try await render(model.entity, camera: camera, size: size, scale: scale)
    }

    @MainActor
    static func render(
        _ entity: Entity, camera: CameraPlacement, size: CGSize, scale: CGFloat,
        storage: ReadbackStorage? = nil
    ) async throws(ThumbnailError) -> CGImage {
        let pixels = try PixelSize(size: size, scale: scale, maxPerSide: maxPixelsPerSide)
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw .renderFailed("no Metal device")
        }
        let renderer: RealityRenderer
        do {
            renderer = try RealityRenderer()
        } catch {
            throw .renderFailed("RealityRenderer: \(error)")
        }
        renderer.entities.append(entity.clone(recursive: true))

        let cameraEntity = Entity()
        cameraEntity.components.set(PerspectiveCameraComponent(
            near: camera.near, far: camera.far, fieldOfViewInDegrees: Framing.verticalFieldOfViewDegrees
        ))
        cameraEntity.look(at: camera.target, from: camera.eye, relativeTo: nil)
        renderer.entities.append(cameraEntity)
        renderer.activeCamera = cameraEntity

        if let environment = await SceneLighting.studioEnvironment() {
            renderer.lighting.resource = environment
        } else {
            renderer.entities.append(SceneLighting.makeFallbackLights())
        }
        // Finder composites the thumbnail, so the background stays transparent.
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: 0))

        let storage = storage ?? ReadbackStorage(hasUnifiedMemory: device.hasUnifiedMemory)
        let texture = try makeTexture(device: device, pixels: pixels, storageMode: storage.mode)
        let output: RealityRenderer.CameraOutput
        do {
            output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        } catch {
            throw .renderFailed("camera output: \(error)")
        }
        try await renderFrame(renderer, output: output)
        if storage.needsSynchronize {
            try await synchronize(texture, device: device)
        }
        return try readImage(from: texture, pixels: pixels)
    }

    @MainActor
    private static func makeTexture(
        device: any MTLDevice, pixels: PixelSize, storageMode: MTLStorageMode
    ) throws(ThumbnailError) -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: pixels.width, height: pixels.height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = storageMode
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw .renderFailed("could not allocate a \(pixels.width)×\(pixels.height) texture")
        }
        return texture
    }

    /// Renders one frame and returns once its command buffer has completed, or on cancellation.
    @MainActor
    private static func renderFrame(
        _ renderer: RealityRenderer, output: RealityRenderer.CameraOutput
    ) async throws(ThumbnailError) {
        do {
            try await awaitCompletion { complete in
                try renderer.updateAndRender(deltaTime: 0, cameraOutput: output, onComplete: { _ in complete() })
            }
        } catch {
            throw .renderFailed("render: \(error)")
        }
    }

    /// Copies a managed texture's GPU contents back to its CPU copy. RealityRenderer does not expose
    /// its command buffer, so this runs on a second one, committed after the render completed.
    @MainActor
    private static func synchronize(_ texture: any MTLTexture, device: any MTLDevice) async throws(ThumbnailError) {
        guard let queue = device.makeCommandQueue(),
              let commandBuffer = queue.makeCommandBuffer(),
              let blit = commandBuffer.makeBlitCommandEncoder()
        else {
            throw .renderFailed("could not encode the texture readback")
        }
        blit.synchronize(resource: texture)
        blit.endEncoding()
        do {
            try await awaitCompletion { complete in
                commandBuffer.addCompletedHandler { _ in complete() }
                commandBuffer.commit()
            }
        } catch {
            throw .renderFailed("texture readback: \(error)")
        }
        if let error = commandBuffer.error {
            throw .renderFailed("texture readback: \(error)")
        }
    }

    /// The texture's bytes as a premultiplied BGRA sRGB CGImage.
    private static func readImage(from texture: any MTLTexture, pixels: PixelSize) throws(ThumbnailError) -> CGImage {
        let bytesPerRow = pixels.width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * pixels.height)
        texture.getBytes(
            &bytes, bytesPerRow: bytesPerRow,
            from: MTLRegionMake2D(0, 0, pixels.width, pixels.height), mipmapLevel: 0
        )
        premultiplyInEncodedSpace(&bytes)
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
            .union(.byteOrder32Little)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(
                  width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo, provider: provider,
                  decode: nil, shouldInterpolate: true, intent: .defaultIntent
              )
        else {
            throw .renderFailed("could not wrap the rendered pixels in a CGImage")
        }
        return image
    }
}

extension ThumbnailRenderer {
    /// The renderer blends in linear light and only then sRGB-encodes, so a partly covered pixel
    /// holds `encode(colour × α)`, which is more than α: invalid as premultiplied sRGB, and it
    /// composites as a bright fringe. Rewrites each such BGRA pixel to `encode(colour) × α`, the
    /// premultiplication CoreGraphics expects; opaque and fully transparent pixels are unchanged.
    static func premultiplyInEncodedSpace(_ bgra: inout [UInt8]) {
        for alphaIndex in stride(from: 3, to: bgra.count, by: 4) {
            let alpha = bgra[alphaIndex]
            guard alpha > 0, alpha < 255 else { continue }
            let coverage = Float(alpha) / 255
            for index in alphaIndex - 3 ..< alphaIndex {
                let colour = min(1, srgbDecode(Float(bgra[index]) / 255) / coverage)
                bgra[index] = UInt8((srgbEncode(colour) * coverage * 255).rounded())
            }
        }
    }

    private static func srgbDecode(_ value: Float) -> Float {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func srgbEncode(_ linear: Float) -> Float {
        linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }
}

/// Awaits a completion callback that may never come (a GPU that hangs): returns on the first of
/// `complete()` or the task's cancellation, which throws `CancellationError`. The continuation is
/// resumed exactly once; a `complete()` after cancellation is ignored. `start` throwing ends the
/// wait with its error.
@MainActor
func awaitCompletion(_ start: (_ complete: @escaping @Sendable () -> Void) throws -> Void) async throws {
    let once = OnceContinuation()
    try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            once.set(continuation)
            // A cancel that came before `set` found nothing to resume; its flag is already set.
            if Task.isCancelled {
                once.resume(throwing: CancellationError())
                return
            }
            do {
                try start { once.resume(throwing: nil) }
            } catch {
                once.resume(throwing: error)
            }
        }
    } onCancel: {
        once.resume(throwing: CancellationError())
    }
}

/// A continuation that the first `resume` takes; later calls do nothing.
private final class OnceContinuation: Sendable {
    private let continuation = Mutex<CheckedContinuation<Void, any Error>?>(nil)

    func set(_ continuation: CheckedContinuation<Void, any Error>) {
        self.continuation.withLock { $0 = continuation }
    }

    func resume(throwing error: (any Error)?) {
        guard let continuation = continuation.withLock({ $0.take() }) else { return }
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }
}

/// Where the render target lives so the CPU can read it: shared memory on Apple silicon; managed,
/// and synchronized after the render, on a discrete GPU, where textures cannot be shared.
struct ReadbackStorage: Equatable {
    let mode: MTLStorageMode
    let needsSynchronize: Bool

    init(mode: MTLStorageMode, needsSynchronize: Bool) {
        self.mode = mode
        self.needsSynchronize = needsSynchronize
    }

    init(hasUnifiedMemory: Bool) {
        self = hasUnifiedMemory
            ? ReadbackStorage(mode: .shared, needsSynchronize: false)
            : ReadbackStorage(mode: .managed, needsSynchronize: true)
    }
}

/// Where the thumbnail camera sits; `ThumbnailRenderer` takes it from a model's `Framing`.
struct CameraPlacement {
    var eye: SIMD3<Float>
    var target: SIMD3<Float>
    var near: Float
    var far: Float
}

/// A render target's size in pixels: `size × scale`, rounded, at least 1, and scaled down to
/// `maxPerSide` on the longer side.
struct PixelSize: Equatable {
    let width: Int
    let height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    init(size: CGSize, scale: CGFloat, maxPerSide: Int) throws(ThumbnailError) {
        let width = size.width * scale
        let height = size.height * scale
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            throw .renderFailed("invalid thumbnail size \(size) × \(scale)")
        }
        let shrink = min(1, CGFloat(maxPerSide) / max(width, height))
        self.width = max(1, Int((width * shrink).rounded()))
        self.height = max(1, Int((height * shrink).rounded()))
    }
}
