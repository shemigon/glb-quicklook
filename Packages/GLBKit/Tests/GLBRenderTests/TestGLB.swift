import Foundation
@testable import GLBFormat
@testable import GLBRender

/// Builds small GLB files in memory. Nothing here validates: tests use it to build the hostile
/// inputs `ValidatedGLTF` would have refused, and feed them past it through `ModelLoader.convert`.
struct TestGLB {
    private(set) var bin = Data()
    private(set) var bufferViews: [[String: Any]] = []
    private(set) var accessors: [[String: Any]] = []

    static let triangle: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0]

    /// Appends `data` as a 4-byte-aligned buffer view and returns its index.
    mutating func addBufferView(_ data: Data) -> Int {
        while bin.count % 4 != 0 { bin.append(0) }
        bufferViews.append(["buffer": 0, "byteOffset": bin.count, "byteLength": data.count])
        bin.append(data)
        return bufferViews.count - 1
    }

    /// Appends float data and an accessor over it of `type` ("SCALAR", "VEC3", …); returns the
    /// accessor index. `count` defaults to what the values hold.
    mutating func addFloats(_ values: [Float], type: String, count: Int? = nil, minMax: Bool = false) -> Int {
        let components = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4][type]!
        let view = addBufferView(values.withUnsafeBytes { Data($0) })
        var accessor: [String: Any] = [
            "bufferView": view, "componentType": 5126, "type": type, "count": count ?? values.count / components,
        ]
        if minMax {
            let columns = (0..<components).map { c in stride(from: c, to: values.count, by: components).map { values[$0] } }
            accessor["min"] = columns.map { $0.min()! }
            accessor["max"] = columns.map { $0.max()! }
        }
        accessors.append(accessor)
        return accessors.count - 1
    }

    mutating func addIndices(_ values: [UInt16]) -> Int {
        addAccessor(values.withUnsafeBytes { Data($0) }, componentType: 5123, type: "SCALAR", count: values.count)
    }

    /// Four joint indices per vertex, as unsigned bytes.
    mutating func addJoints(_ values: [UInt8]) -> Int {
        addAccessor(Data(values), componentType: 5121, type: "VEC4", count: values.count / 4)
    }

    /// `count` VEC3 floats with no buffer view, `values` substituted at indices 0, 1, … by sparse
    /// storage.
    mutating func addSparseVec3(count: Int, values: [Float]) -> Int {
        let substituted = values.count / 3
        let indices = addBufferView(Data((0..<substituted).map { UInt8($0) }))
        let valueView = addBufferView(values.withUnsafeBytes { Data($0) })
        accessors.append([
            "componentType": 5126, "type": "VEC3", "count": count,
            "sparse": [
                "count": substituted,
                "indices": ["bufferView": indices, "componentType": 5121],
                "values": ["bufferView": valueView],
            ] as [String: Any],
        ])
        return accessors.count - 1
    }

    private mutating func addAccessor(_ data: Data, componentType: Int, type: String, count: Int) -> Int {
        let view = addBufferView(data)
        accessors.append(["bufferView": view, "componentType": componentType, "type": type, "count": count])
        return accessors.count - 1
    }

    /// An accessor with no buffer view: zeros, and what a Draco primitive's JSON accessors look like.
    mutating func addAccessorWithoutData(componentType: Int, type: String, count: Int) -> Int {
        accessors.append(["componentType": componentType, "type": type, "count": count])
        return accessors.count - 1
    }

    /// A GLB whose JSON is `json` plus the asset, buffer, buffer views and accessors added so far.
    func encoded(_ json: [String: Any]) -> Data {
        GLBContainer.encode(json: document(json, bufferURI: nil), bin: bin)
    }

    /// A `.gltf` whose JSON is `json` plus everything added so far, its buffer read from `bufferURI`;
    /// the bytes for that file are `bin`.
    func gltf(_ json: [String: Any], bufferURI: String) -> Data {
        document(json, bufferURI: bufferURI)
    }

    private func document(_ json: [String: Any], bufferURI: String?) -> Data {
        var document = json
        document["asset"] = ["version": "2.0"]
        if !bin.isEmpty {
            var buffer: [String: Any] = ["byteLength": bin.count]
            buffer["uri"] = bufferURI
            document["buffers"] = [buffer]
        }
        if !bufferViews.isEmpty { document["bufferViews"] = bufferViews }
        if !accessors.isEmpty { document["accessors"] = accessors }
        return try! JSONSerialization.data(withJSONObject: document)
    }

    /// One node with one mesh of one primitive, as scene 0.
    static func scene(primitive: [String: Any], extra: [String: Any] = [:]) -> [String: Any] {
        var json: [String: Any] = [
            "scene": 0,
            "scenes": [["nodes": [0]]],
            "nodes": [["mesh": 0]],
            "meshes": [["primitives": [primitive]]],
        ]
        json.merge(extra) { _, new in new }
        return json
    }

    /// The indexed triangle, plus whatever `extra` JSON a test adds (animations, extensions).
    static func indexedTriangle(indices: [UInt16] = [0, 1, 2], extra: [String: Any] = [:]) -> (TestGLB, [String: Any]) {
        var glb = TestGLB()
        let position = glb.addFloats(triangle, type: "VEC3", minMax: true)
        let index = glb.addIndices(indices)
        return (glb, scene(primitive: ["attributes": ["POSITION": position], "indices": index], extra: extra))
    }
}

extension ModelLoader {
    /// `convert` on bytes that never passed `ValidatedGLTF`.
    @MainActor
    static func convertUnvalidated(_ data: Data, limits: Limits = .preview) async throws(ModelLoadError) -> ConvertedModel {
        try await convert(limits: limits) { () throws(ModelLoadError) -> ValidatedBytes in
            ValidatedBytes(data: data, summary: ModelSummary(fileName: "test.glb"))
        }
    }
}
