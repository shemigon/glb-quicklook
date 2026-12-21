import CoreGraphics
import Foundation
import Metal
import RealityKit
import Testing
@testable import GLBRender

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ThumbnailRendererTests {
    /// A unit cube seen from the front-right, filling most of the frame.
    private let camera = CameraPlacement(eye: SIMD3(1.6, 1.2, 2.4), target: .zero, near: 0.01, far: 100)

    private func makeRedBox() -> ModelEntity {
        ModelEntity(mesh: .generateBox(size: 1), materials: [SimpleMaterial(color: .red, isMetallic: false)])
    }

    @Test func rendersTheModelOpaqueOnATransparentBackgroundAtThePixelSize() async throws {
        let image = try await ThumbnailRenderer.render(
            makeRedBox(), camera: camera, size: CGSize(width: 64, height: 48), scale: 2
        )

        #expect(image.width == 128)
        #expect(image.height == 96)
        let pixels = try #require(RGBAPixels(image))
        for corner in [(0, 0), (127, 0), (0, 95), (127, 95)] {
            #expect(pixels[corner.0, corner.1].alpha == 0, "corner \(corner) is background")
        }
        let centre = pixels[64, 48]
        #expect(centre.alpha == 255)
        #expect(centre.red > 2 * max(centre.green, centre.blue), "centre \(centre) is the red box")
    }

    @Test func edgePixelsAreValidPremultipliedColour() async throws {
        let image = try await ThumbnailRenderer.render(
            makeRedBox(), camera: camera, size: CGSize(width: 64, height: 64), scale: 2
        )

        #expect(image.alphaInfo == .premultipliedFirst)
        #expect(image.byteOrderInfo == .order32Little)
        let bgra = try #require(image.dataProvider?.data as Data?)
        let pixels = stride(from: 0, to: bgra.count, by: 4).map { Array(bgra[$0 ..< $0 + 4]) }
        #expect(pixels.contains { $0[3] > 0 && $0[3] < 255 }, "the box has anti-aliased edges")
        #expect(pixels.filter { $0[0 ..< 3].max()! > $0[3] }.count == 0, "no channel exceeds alpha")
    }

    /// The discrete-GPU path, forced on this machine: managed textures also exist on Apple silicon.
    @Test func managedStorageIsSynchronizedBeforeReadback() async throws {
        let image = try await ThumbnailRenderer.render(
            makeRedBox(), camera: camera, size: CGSize(width: 32, height: 32), scale: 2,
            storage: ReadbackStorage(mode: .managed, needsSynchronize: true)
        )

        let pixels = try #require(RGBAPixels(image))
        let centre = pixels[32, 32]
        #expect(centre.alpha == 255)
        #expect(centre.red > 2 * max(centre.green, centre.blue), "centre \(centre) is the red box")
    }

    @Test func leavesTheCallersEntityOutOfTheScene() async throws {
        let box = makeRedBox()

        _ = try await ThumbnailRenderer.render(box, camera: camera, size: CGSize(width: 16, height: 16), scale: 1)

        #expect(box.scene == nil)
        #expect(box.parent == nil)
    }
}

@Suite struct PremultiplyInEncodedSpaceTests {
    // Expected values from the sRGB transfer functions (IEC 61966-2-1), computed independently.
    @Test(arguments: [
        ([188, 100, 60, 128], [128, 69, 42, 128]),  // edge pixel: encode(linear × α) → encode(linear) × α
        ([30, 30, 30, 200], [27, 27, 27, 200]),
        ([10, 20, 30, 255], [10, 20, 30, 255]),  // opaque: unchanged
        ([0, 0, 0, 0], [0, 0, 0, 0]),  // background: unchanged
    ] as [([UInt8], [UInt8])])
    func rewritesPartlyCoveredPixels(input: [UInt8], expected: [UInt8]) {
        var pixel = input
        ThumbnailRenderer.premultiplyInEncodedSpace(&pixel)
        #expect(pixel == expected)
    }
}

@Suite struct ReadbackStorageTests {
    @Test func unifiedMemorySharesTheTexture() {
        #expect(ReadbackStorage(hasUnifiedMemory: true) == ReadbackStorage(mode: .shared, needsSynchronize: false))
    }

    @Test func discreteGPUManagesAndSynchronizesTheTexture() {
        #expect(ReadbackStorage(hasUnifiedMemory: false) == ReadbackStorage(mode: .managed, needsSynchronize: true))
    }
}

@Suite struct PixelSizeTests {
    @Test(arguments: [
        (CGSize(width: 64, height: 64), 2.0, PixelSize(width: 128, height: 128)),
        (CGSize(width: 10.3, height: 10.7), 1.0, PixelSize(width: 10, height: 11)),
        (CGSize(width: 512, height: 512), 2.0, PixelSize(width: 1024, height: 1024)),
        (CGSize(width: 1024, height: 512), 2.0, PixelSize(width: 1024, height: 512)),
        (CGSize(width: 0.1, height: 0.1), 1.0, PixelSize(width: 1, height: 1)),
    ])
    func isTheScaledSizeCappedAtTheMaximumKeepingTheAspectRatio(size: CGSize, scale: CGFloat, expected: PixelSize) throws {
        #expect(try PixelSize(size: size, scale: scale, maxPerSide: 1024) == expected)
    }

    @Test(arguments: [CGSize(width: 0, height: 10), CGSize(width: -5, height: 10), CGSize(width: CGFloat.nan, height: 10)])
    func rejectsSizesWithNoPixels(size: CGSize) {
        let error = #expect(throws: ThumbnailError.self) { try PixelSize(size: size, scale: 1, maxPerSide: 1024) }
        guard case .renderFailed = error else {
            Issue.record("expected .renderFailed, got \(String(describing: error))")
            return
        }
    }
}

/// An image redrawn into a known RGBA, premultiplied-last, sRGB layout so tests can read pixels.
private struct RGBAPixels {
    struct Pixel: CustomStringConvertible {
        let red, green, blue, alpha: UInt8
        var description: String { "rgba(\(red), \(green), \(blue), \(alpha))" }
    }

    private let bytes: [UInt8]
    private let width: Int

    init?(_ image: CGImage) {
        width = image.width
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                      bytesPerRow: image.width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }

    /// `y` counts from the top row.
    subscript(x: Int, y: Int) -> Pixel {
        let offset = (y * width + x) * 4
        return Pixel(red: bytes[offset], green: bytes[offset + 1], blue: bytes[offset + 2], alpha: bytes[offset + 3])
    }
}
