import Foundation
import simd
import Testing
@testable import GLBFormat

@Suite struct CapabilitiesClassification {
    private static func os(_ major: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: 0, patchVersion: 0)
    }

    @Test(arguments: [15, 26, 27])
    func coreExtensionsOnEveryOS(_ major: Int) {
        let capabilities = Capabilities.current(os: Self.os(major))
        for name in ["KHR_draco_mesh_compression", "KHR_texture_basisu", "KHR_lights_punctual",
                     "KHR_materials_unlit", "KHR_materials_emissive_strength"] {
            #expect(capabilities.supportedExtensions.contains(name), "\(name) on macOS \(major)")
        }
        for name in ["KHR_texture_transform", "KHR_materials_clearcoat", "KHR_mesh_quantization"] {
            #expect(capabilities.approximatedExtensions.contains(name), "\(name) on macOS \(major)")
        }
        for name in ["EXT_meshopt_compression", "KHR_meshopt_compression"] {
            #expect(!capabilities.supportedExtensions.contains(name) && !capabilities.approximatedExtensions.contains(name))
        }
        #expect(capabilities.supportedExtensions.isDisjoint(with: capabilities.approximatedExtensions))
    }

    @Test(arguments: [15, 26])
    func gaussianSplatsApproximatedBeforeMacOS27(_ major: Int) {
        let capabilities = Capabilities.current(os: Self.os(major))
        #expect(capabilities.approximatedExtensions.contains("KHR_gaussian_splatting"))
        #expect(!capabilities.supportedExtensions.contains("KHR_gaussian_splatting"))
    }

    @Test func gaussianSplatsOnMacOS27FollowTheConverterBuild() {
        let capabilities = Capabilities.current(os: Self.os(27))
        #if compiler(>=6.4) && os(macOS) && !targetEnvironment(simulator)
        #expect(capabilities.supportedExtensions.contains("KHR_gaussian_splatting"))
        #else
        #expect(capabilities.approximatedExtensions.contains("KHR_gaussian_splatting"))
        #endif
    }

    @Test func requiredMeshoptNamesItself() throws {
        var fixture = Fixture.triangle()
        fixture.declare("KHR_meshopt_compression", required: true)
        fixture.declare("EXT_meshopt_compression", required: true)
        #expect(try failure(fixture.glb(), capabilities: .current(os: Self.os(27)))
                == .requiresExtension(["KHR_meshopt_compression", "EXT_meshopt_compression"]))
    }
}

/// Bounds and the framing worked out by hand for a 60° field of view: the bounding sphere's radius
/// r is half the box diagonal (0.5 for a point), distance = r / sin 30° = 2r, near = r / 100,
/// far = 10 (distance + r).
struct FramingCase: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let low: SIMD3<Float>, high: SIMD3<Float>
    let target: SIMD3<Float>
    let distance: Float, near: Float, far: Float

    static let all = [
        FramingCase(testDescription: "unit cube", low: .init(repeating: -0.5), high: .init(repeating: 0.5),
                    target: .zero, distance: 1.7320508, near: 0.008660254, far: 25.980762),
        FramingCase(testDescription: "flat square", low: .init(-1, 0, -1), high: .init(1, 0, 1),
                    target: .zero, distance: 2.828427, near: 0.014142136, far: 42.426407),
        FramingCase(testDescription: "point", low: .init(3, 4, 5), high: .init(3, 4, 5),
                    target: .init(3, 4, 5), distance: 1, near: 0.005, far: 15),
        FramingCase(testDescription: "two-millimetre segment", low: .zero, high: .init(0.002, 0, 0),
                    target: .init(0.001, 0, 0), distance: 0.002, near: 0.00001, far: 0.03),
        FramingCase(testDescription: "huge cube", low: .init(repeating: -1e6), high: .init(repeating: 1e6),
                    target: .zero, distance: 3_464_101.6, near: 17_320.508, far: 51_961_524),
    ]
}

@Suite struct FramingCases {
    @Test(arguments: FramingCase.all)
    func framesTheBounds(_ expected: FramingCase) {
        let framing = Framing(boundsMin: expected.low, boundsMax: expected.high, verticalFieldOfViewDegrees: 60)
        #expect(framing.target == expected.target)
        #expect(Self.isClose(framing.distance, expected.distance))
        #expect(Self.isClose(framing.near, expected.near))
        #expect(Self.isClose(framing.far, expected.far))
        // The three-quarter view direction (0.6, 0.45, 1), normalized.
        #expect(simd_length(simd_normalize(framing.eye - framing.target) - SIMD3(0.48, 0.36, 0.8)) < 1e-5)
    }

    @Test func clippingPlanesScaleWithTheModel() {
        let unit = Framing(boundsMin: .init(repeating: -0.5), boundsMax: .init(repeating: 0.5), verticalFieldOfViewDegrees: 60)
        let huge = Framing(boundsMin: .init(repeating: -1e6), boundsMax: .init(repeating: 1e6), verticalFieldOfViewDegrees: 60)
        let scale: Float = 2e6
        #expect(abs(huge.near / unit.near - scale) / scale < 1e-3)
        #expect(abs(huge.far / unit.far - scale) / scale < 1e-3)
    }

    private static func isClose(_ value: Float, _ expected: Float) -> Bool {
        abs(value - expected) <= abs(expected) * 1e-5
    }

    @Test func nonFiniteBoundsFallBackToTheOrigin() {
        let framing = Framing(boundsMin: .init(repeating: .nan), boundsMax: .init(repeating: .infinity),
                              verticalFieldOfViewDegrees: .nan)
        #expect(framing.target == .zero)
        #expect(framing.distance.isFinite && framing.distance > 0)
    }
}

@Suite struct ModelLoadErrorText {
    @Test func messagesAreShortAndUserFacing() {
        #expect(ModelLoadError.needsFolderAccess.errorDescription
                == "This glTF keeps its data in separate files. Open it in GLBLook to view it.")
        #expect(ModelLoadError.overBudget("12 GB").errorDescription == "This model is too large to preview.")
        #expect(ModelLoadError.notGLTF("accessor 3 misaligned").errorDescription?.contains("accessor") == false)
    }

    @Test func requiresExtensionNamesThem() throws {
        let text = try #require(ModelLoadError.requiresExtension(["EXT_meshopt_compression", "KHR_x"]).errorDescription)
        #expect(text.contains("EXT_meshopt_compression") && text.contains("KHR_x"))
    }
}
