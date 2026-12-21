import Foundation

/// What this OS and this build can draw. The single owner of the supported-extension set.
///
/// The classification reads the vendored converter, `Sources/GLTFConverter/GLTFRealityKit.swift`;
/// re-check it whenever that file changes. An extension in neither set is stripped from every
/// file, and a file that requires one fails with `.requiresExtension`.
public struct Capabilities: Sendable, Equatable {
    /// Drawn faithfully.
    public let supportedExtensions: Set<String>
    /// Drawn approximately or ignored without breaking the model; the UI shows "Approximate render".
    public let approximatedExtensions: Set<String>

    public init(supportedExtensions: Set<String>, approximatedExtensions: Set<String>) {
        self.supportedExtensions = supportedExtensions
        self.approximatedExtensions = approximatedExtensions
    }

    public static func current(
        os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> Capabilities {
        var supported: Set<String> = [
            // Decoded by the GLBDraco plugin before the converter sees the primitive.
            ExtensionName.dracoMeshCompression,
            // KTX2 path in `textureResource(for:)`, gated on macOS 15, this package's floor.
            ExtensionName.textureBasisu,
            // `texture(for:)` prefers `webpSource`.
            ExtensionName.textureWebp,
            // `convert(node:)` maps directional, point and spot lights.
            ExtensionName.lightsPunctual,
            // `convert(material:)` builds an `UnlitMaterial`.
            ExtensionName.materialsUnlit,
            // `material.emissiveIntensity = emissive.emissiveStrength`.
            ExtensionName.materialsEmissiveStrength,
        ]
        var approximated: Set<String> = [
            // `texture(for:)` reads only `transform.texCoord`; offset, scale and rotation are
            // ignored.
            ExtensionName.textureTransform,
            // Factor, roughness and their textures are mapped; `clearcoatNormalTexture` is not.
            ExtensionName.materialsClearcoat,
            // `packedFloat3Array` returns nil for non-float POSITION and NORMAL, so quantized
            // geometry loses those attributes.
            ExtensionName.meshQuantization,
            // Not read by `convert(material:)` at all (sheen is a TODO there): the base PBR
            // material is drawn without them.
            "KHR_materials_transmission", "KHR_materials_volume", "KHR_materials_sheen",
            "KHR_materials_specular", "KHR_materials_ior", "KHR_materials_iridescence",
            "KHR_materials_anisotropy", "KHR_materials_dispersion",
            "KHR_materials_diffuse_transmission", "KHR_materials_variants",
            // Only a deprecation message is printed; the metal/rough fallback is drawn.
            "KHR_materials_pbrSpecularGlossiness",
        ]
        if gaussianSplatsAvailable(os: os) {
            supported.insert(ExtensionName.gaussianSplatting)
        } else {
            // Without the macOS 27 splat branch the primitive is POINTS, which
            // `convert(primitive:)` skips.
            approximated.insert(ExtensionName.gaussianSplatting)
        }
        return Capabilities(supportedExtensions: supported, approximatedExtensions: approximated)
    }

    /// The converter's splat branch in `convert(node:)` is compiled under
    /// `compiler(>=6.4) && os(macOS) && !targetEnvironment(simulator)` and taken on macOS 27.
    private static func gaussianSplatsAvailable(os: OperatingSystemVersion) -> Bool {
        #if compiler(>=6.4) && os(macOS) && !targetEnvironment(simulator)
        return os.majorVersion >= 27
        #else
        return false
        #endif
    }
}

/// Names of the extensions GLBFormat models. One owner, so the capability set, the allowlist and
/// the typed document cannot spell a name two ways.
enum ExtensionName {
    static let dracoMeshCompression = "KHR_draco_mesh_compression"
    static let textureBasisu = "KHR_texture_basisu"
    static let textureWebp = "EXT_texture_webp"
    static let textureTransform = "KHR_texture_transform"
    static let lightsPunctual = "KHR_lights_punctual"
    static let materialsUnlit = "KHR_materials_unlit"
    static let materialsEmissiveStrength = "KHR_materials_emissive_strength"
    static let materialsClearcoat = "KHR_materials_clearcoat"
    static let meshQuantization = "KHR_mesh_quantization"
    static let gaussianSplatting = "KHR_gaussian_splatting"
}
