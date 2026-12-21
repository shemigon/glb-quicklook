import Foundation

/// The extension allowlist. An extension object reaches the output only if GLBFormat models it
/// (`GLTFDocument` decodes it and `DocumentValidator` checks every reference in it) at the place
/// the spec puts it, and `Capabilities` lists it. Everything else is stripped everywhere.
/// `EXT_meshopt_compression` and `KHR_meshopt_compression` are deliberately never modeled:
/// GLTFKit2 decodes meshopt from the extension's own buffer, offset and count unchecked.
struct ExtensionPolicy {
    /// Extensions that survive into the output.
    let kept: Set<String>
    let notes: [ModelSummary.RenderNote]
    let used: [String]
    let required: [String]

    /// Where each modeled extension may appear.
    private static let modeled: [JSONPlace: Set<String>] = [
        .root: [ExtensionName.lightsPunctual],
        .node: [ExtensionName.lightsPunctual],
        .primitive: [ExtensionName.dracoMeshCompression, ExtensionName.gaussianSplatting],
        .material: [ExtensionName.materialsUnlit, ExtensionName.materialsEmissiveStrength,
                    ExtensionName.materialsClearcoat],
        .texture: [ExtensionName.textureBasisu, ExtensionName.textureWebp],
        .textureInfo: [ExtensionName.textureTransform],
    ]
    /// Modeled extensions that have no extension object.
    private static let declarationOnly: Set = [ExtensionName.meshQuantization]

    /// Decides what survives; throws `.requiresExtension` naming every required extension that
    /// is stripped and not even approximately drawable.
    init(root: [String: Any], capabilities: Capabilities) throws(ModelLoadError) {
        guard let used = Self.names(root["extensionsUsed"]), let required = Self.names(root["extensionsRequired"]) else {
            throw .notGLTF("extensionsUsed/extensionsRequired are not string arrays")
        }
        let drawable = capabilities.supportedExtensions.union(capabilities.approximatedExtensions)
        let modeled = Self.modeled.values.reduce(Self.declarationOnly) { $0.union($1) }
        kept = modeled.intersection(drawable)

        var notes: [ModelSummary.RenderNote] = []
        var missing: [String] = []
        for name in Self.unique(used + required) {
            if capabilities.approximatedExtensions.contains(name) {
                notes.append(.extensionApproximated(name))
            } else if kept.contains(name) {
                continue
            } else if required.contains(name) {
                missing.append(name)
            } else {
                notes.append(.extensionApproximated(name))
            }
        }
        guard missing.isEmpty else { throw .requiresExtension(missing) }
        self.notes = notes
        self.used = Self.unique(used).filter(kept.contains)
        // GLTFKit2 0.5.16 lists this extension as "KHR_emissive_strength" in its supported set, so
        // it rejects a file that requires the real name. Declaring it used-only removes only that
        // check; parsing and rendering of the extension object are unchanged.
        self.required = Self.unique(required).filter(kept.contains)
            .filter { $0 != ExtensionName.materialsEmissiveStrength }
    }

    /// `root` with every extension object outside the allowlist removed, and the declarations
    /// rewritten to what survives.
    func strip(_ root: [String: Any]) -> [String: Any] {
        var cleaned = clean(root, at: .root)
        cleaned["extensionsUsed"] = used.isEmpty ? nil : used
        cleaned["extensionsRequired"] = required.isEmpty ? nil : required
        return cleaned
    }

    private func clean(_ object: [String: Any], at place: JSONPlace) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in object {
            switch key {
            case "extras":
                result[key] = value  // application data: no parser reads extensions in it
            case "extensions":
                guard let extensions = value as? [String: Any] else { continue }
                let allowed = (Self.modeled[place] ?? []).intersection(kept)
                var survivors: [String: Any] = [:]
                for (name, body) in extensions where allowed.contains(name) {
                    survivors[name] = cleanValue(body, at: place.insideExtension(name))
                }
                if !survivors.isEmpty { result[key] = survivors }
            default:
                result[key] = cleanValue(value, at: place.child(key))
            }
        }
        return result
    }

    private func cleanValue(_ value: Any, at place: JSONPlace) -> Any {
        if let object = value as? [String: Any] { return clean(object, at: place) }
        if let array = value as? [Any] { return array.map { cleanValue($0, at: place) } }
        return value
    }

    private static func names(_ value: Any?) -> [String]? {
        guard let value else { return [] }
        return value as? [String]
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}

/// Which kind of glTF object a JSON value is, as far as extension placement is concerned.
/// Arrays take the place of their elements.
enum JSONPlace: Hashable {
    case root, node, mesh, primitive, material, pbr, textureInfo, texture, clearcoat, other

    func child(_ key: String) -> JSONPlace {
        switch (self, key) {
        case (.root, "nodes"): .node
        case (.root, "meshes"): .mesh
        case (.root, "materials"): .material
        case (.root, "textures"): .texture
        case (.mesh, "primitives"): .primitive
        case (.material, "pbrMetallicRoughness"): .pbr
        case (.material, "normalTexture"), (.material, "occlusionTexture"), (.material, "emissiveTexture"),
             (.pbr, "baseColorTexture"), (.pbr, "metallicRoughnessTexture"),
             (.clearcoat, "clearcoatTexture"), (.clearcoat, "clearcoatRoughnessTexture"),
             (.clearcoat, "clearcoatNormalTexture"):
            .textureInfo
        default: .other
        }
    }

    func insideExtension(_ name: String) -> JSONPlace {
        name == ExtensionName.materialsClearcoat ? .clearcoat : .other
    }
}
