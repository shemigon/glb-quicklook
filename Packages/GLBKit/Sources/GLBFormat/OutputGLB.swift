import Foundation

/// An image that passed inspection, and where its bytes come from.
struct KeptImage {
    enum Source {
        /// Already inside a buffer view of the input; that view is copied anyway.
        case bufferView(Int)
        /// Read from a URI; appended as a new buffer view.
        case bytes(Data)
    }

    let index: Int
    let kind: ImageInspector.Kind
    let source: Source
}

/// Builds the self-contained GLB: every buffer view copied into one BIN chunk at an 8-byte
/// boundary, images moved into buffer views, one buffer, and no `uri` key anywhere. The JSON is
/// the stripped input object with only those fields rewritten, so names, extras and factors
/// survive.
struct OutputGLB {
    private static let segmentAlignment = 8

    let root: [String: Any]
    let buffers: [Data]
    let bufferViews: [GLTFDocument.BufferView]
    let images: [KeptImage]
    let skippedAnimations: Set<Int>
    let inputRanges: [Int: ClosedRange<Float>]
    let maxBytes: Int

    func encode() throws(ModelLoadError) -> Data {
        var root = root
        var bin = Data()
        var views = (root["bufferViews"] as? [[String: Any]]) ?? []
        for (index, view) in bufferViews.enumerated() {
            let start = view.byteOffset ?? 0
            let bytes = buffers[view.buffer]
            let segment = bytes[(bytes.startIndex + start)..<(bytes.startIndex + start + view.byteLength)]
            views[index]["buffer"] = 0
            views[index]["byteOffset"] = try append(segment, to: &bin)
        }
        var imageObjects: [[String: Any]] = []
        var remap: [Int: Int] = [:]
        let originalImages = (root["images"] as? [[String: Any]]) ?? []
        for image in images {
            var object = originalImages[image.index]
            object["uri"] = nil
            object["mimeType"] = image.kind.mimeType
            switch image.source {
            case .bufferView(let view):
                object["bufferView"] = view
            case .bytes(let data):
                let offset = try append(data, to: &bin)
                views.append(["buffer": 0, "byteOffset": offset, "byteLength": data.count])
                object["bufferView"] = views.count - 1
            }
            remap[image.index] = imageObjects.count
            imageObjects.append(object)
        }
        root["bufferViews"] = views.isEmpty ? nil : views
        root["images"] = imageObjects.isEmpty ? nil : imageObjects
        root["buffers"] = bin.isEmpty ? nil : [["byteLength": bin.count]]
        root["textures"] = (root["textures"] as? [[String: Any]])?.map { Self.remapSources(of: $0, remap) }
        rewriteAnimations(in: &root)

        let json: Data
        do {
            json = try JSONSerialization.data(withJSONObject: Self.removingURIs(root), options: [.withoutEscapingSlashes])
        } catch {
            throw .notGLTF("output JSON: \(error.localizedDescription)")
        }
        guard json.count <= Int(UInt32.max) - bin.count - 64 else { throw .overBudget("output GLB over 4 GiB") }
        return GLBContainer.encode(json: json, bin: bin)
    }

    /// Appends `bytes` at the next 8-byte boundary and returns its offset.
    private func append(_ bytes: Data, to bin: inout Data) throws(ModelLoadError) -> Int {
        let offset = bin.count.alignedUp(to: Self.segmentAlignment)
        guard bytes.count <= maxBytes - offset else { throw .overBudget("output buffer over \(maxBytes) bytes") }
        bin.append(contentsOf: repeatElement(0, count: offset - bin.count))
        bin.append(bytes)
        return offset
    }

    /// Points a texture at the output index of each image it uses, dropping references to
    /// images that did not survive.
    private static func remapSources(of texture: [String: Any], _ remap: [Int: Int]) -> [String: Any] {
        var texture = texture
        texture["source"] = (texture["source"] as? Int).flatMap { remap[$0] }
        if var extensions = texture["extensions"] as? [String: Any] {
            for name in [ExtensionName.textureBasisu, ExtensionName.textureWebp] {
                guard var body = extensions[name] as? [String: Any] else { continue }
                if let source = (body["source"] as? Int).flatMap({ remap[$0] }) {
                    body["source"] = source
                    extensions[name] = body
                } else {
                    extensions[name] = nil
                }
            }
            texture["extensions"] = extensions.isEmpty ? nil : extensions
        }
        return texture
    }

    /// Drops skipped animations, and writes each kept input accessor's `min`/`max` from its
    /// data: GLTFKit2 resamples between those two values, so they must not be the file's claim.
    private func rewriteAnimations(in root: inout [String: Any]) {
        guard let animations = root["animations"] as? [[String: Any]] else { return }
        let kept = animations.enumerated().filter { !skippedAnimations.contains($0.offset) }.map(\.element)
        root["animations"] = kept.isEmpty ? nil : kept
        guard var accessors = root["accessors"] as? [[String: Any]] else { return }
        let inputs = kept.flatMap { ($0["samplers"] as? [[String: Any]]) ?? [] }.compactMap { $0["input"] as? Int }
        for input in Set(inputs) {
            guard let range = inputRanges[input], accessors.indices.contains(input) else { continue }
            accessors[input]["min"] = [range.lowerBound]
            accessors[input]["max"] = [range.upperBound]
        }
        root["accessors"] = accessors
    }

    static func removingURIs(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            return object.filter { $0.key != "uri" }.mapValues(removingURIs)
        }
        if let array = value as? [Any] { return array.map(removingURIs) }
        return value
    }
}
