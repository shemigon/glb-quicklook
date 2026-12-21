import Foundation
import Testing
@testable import GLBFormat

/// One defect planted in an otherwise valid triangle, and the error it must produce.
struct HostileCase: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let expected: ErrorKind
    var limits: Limits = .preview
    let plant: @Sendable (inout Fixture) -> Void

    static let all: [HostileCase] = [
        HostileCase(testDescription: "accessor past its bufferView", expected: .notGLTF) {
            $0.set(["accessors", 1, "count"], 4)
        },
        HostileCase(testDescription: "huge accessor count", expected: .overBudget) {
            $0.set(["accessors", 1, "count"], 2_000_000_000)
        },
        HostileCase(testDescription: "count × stride overflows", expected: .notGLTF, limits: unlimitedElements) {
            $0.set(["accessors", 1, "count"], Int.max / 8)
        },
        HostileCase(testDescription: "misaligned accessor data", expected: .notGLTF) {
            // The view starts at 6: its float positions are not 4-byte aligned, but still fit.
            $0.set(["bufferViews", 1, "byteOffset"], 6)
            $0.set(["bufferViews", 1, "byteLength"], 38)
        },
        HostileCase(testDescription: "byteStride not a multiple of 4", expected: .notGLTF) {
            $0.set(["bufferViews", 1, "byteStride"], 13)
        },
        HostileCase(testDescription: "byteStride shorter than the element", expected: .notGLTF) {
            $0.set(["bufferViews", 1, "byteStride"], 8)
        },
        HostileCase(testDescription: "byteStride on index data", expected: .notGLTF) {
            $0.set(["bufferViews", 0, "byteStride"], 4)
        },
        HostileCase(testDescription: "index value past the vertex count", expected: .notGLTF) {
            $0.bin.replaceSubrange(4..<6, with: [3, 0])
        },
        HostileCase(testDescription: "signed index type", expected: .notGLTF) {
            $0.set(["accessors", 0, "componentType"], 5122)
        },
        HostileCase(testDescription: "sparse index past the count", expected: .notGLTF) { fixture in
            var indices = Data(); indices.appendLE(UInt16(5))
            let indexView = fixture.appendBufferView(indices)
            let valueView = fixture.appendBufferView(Data(count: 12))
            fixture.set(["accessors", 1, "sparse"], [
                "count": 1,
                "indices": ["bufferView": indexView, "componentType": 5123],
                "values": ["bufferView": valueView],
            ])
        },
        HostileCase(testDescription: "sparse index rewriting an index buffer out of range", expected: .notGLTF) { fixture in
            var indices = Data(); indices.appendLE(UInt16(0))
            var values = Data(); values.appendLE(UInt16(9))
            let indexView = fixture.appendBufferView(indices)
            let valueView = fixture.appendBufferView(values)
            fixture.set(["accessors", 0, "sparse"], [
                "count": 1,
                "indices": ["bufferView": indexView, "componentType": 5123],
                "values": ["bufferView": valueView],
            ])
        },
        HostileCase(testDescription: "attributes with different counts", expected: .notGLTF) { fixture in
            var normals = Data()
            for _ in 0..<6 { normals.appendLE(Float(0).bitPattern) }
            let view = fixture.appendBufferView(normals)
            var accessors = fixture.json["accessors"] as! [[String: Any]]
            accessors.append(["bufferView": view, "componentType": 5126, "count": 2, "type": "VEC3"])
            fixture.json["accessors"] = accessors
            fixture.set(["meshes", 0, "primitives", 0, "attributes", "NORMAL"], 2)
        },
        HostileCase(testDescription: "sparse 8M-vertex POSITION shared by 100 primitives", expected: .overBudget) { fixture in
            var index = Data(); index.appendLE(UInt32(0))
            let indexView = fixture.appendBufferView(index)
            let valueView = fixture.appendBufferView(Data(count: 12))
            let positions = fixture.appendAccessor([
                "componentType": 5126, "count": 8_000_000, "type": "VEC3",
                "sparse": ["count": 1, "indices": ["bufferView": indexView, "componentType": 5125],
                           "values": ["bufferView": valueView]],
            ])
            let primitive: [String: Any] = ["attributes": ["POSITION": positions], "indices": 0]
            fixture.set(["meshes", 0, "primitives"], Array(repeating: primitive, count: 100))
        },
        HostileCase(testDescription: "vertices × morph targets past the budget", expected: .overBudget) { fixture in
            // No bufferView and no sparse: valid glTF that reads as zeros, at any count, for free.
            let zeros = fixture.appendAccessor(["componentType": 5126, "count": 1_000_000, "type": "VEC3"])
            fixture.set(["meshes", 0, "primitives", 0, "attributes", "POSITION"], zeros)
            fixture.set(["meshes", 0, "primitives", 0, "targets"], Array(repeating: ["POSITION": zeros], count: 100))
        },
        HostileCase(testDescription: "node cycle", expected: .notGLTF) {
            $0.json["nodes"] = [["mesh": 0, "children": [1]], ["children": [0]]]
            $0.json["scenes"] = [["nodes": []]]
        },
        HostileCase(testDescription: "node with two parents", expected: .notGLTF) {
            $0.json["nodes"] = [["children": [2]], ["children": [2]], ["mesh": 0]]
            $0.json["scenes"] = [["nodes": [0, 1]]]
        },
        HostileCase(testDescription: "scene root that is someone's child", expected: .notGLTF) {
            $0.json["nodes"] = [["children": [1]], ["mesh": 0]]
            $0.json["scenes"] = [["nodes": [0, 1]]]
        },
        HostileCase(testDescription: "node chain 300 deep", expected: .overBudget) {
            $0.json["nodes"] = (0..<300).map { $0 < 299 ? ["children": [$0 + 1]] : ["mesh": 0] }
        },
        HostileCase(testDescription: "Draco bufferView past the buffer", expected: .notGLTF) { fixture in
            fixture.declare(ExtensionName.dracoMeshCompression, required: true)
            var views = fixture.json["bufferViews"] as! [[String: Any]]
            views.append(["buffer": 0, "byteOffset": 40, "byteLength": 100])
            fixture.json["bufferViews"] = views
            fixture.set(["meshes", 0, "primitives", 0, "extensions", ExtensionName.dracoMeshCompression],
                        ["bufferView": 2, "attributes": ["POSITION": 0]])
        },
        HostileCase(testDescription: "Draco data over the cap", expected: .overBudget, limits: tinyDraco) { fixture in
            fixture.declare(ExtensionName.dracoMeshCompression, required: true)
            let view = fixture.appendBufferView(Data(count: 64))
            fixture.set(["meshes", 0, "primitives", 0, "extensions", ExtensionName.dracoMeshCompression],
                        ["bufferView": view, "attributes": ["POSITION": 0]])
        },
        HostileCase(testDescription: "Draco attribute id negative", expected: .notGLTF) { fixture in
            fixture.declare(ExtensionName.dracoMeshCompression, required: true)
            let view = fixture.appendBufferView(Data(count: 8))
            fixture.set(["meshes", 0, "primitives", 0, "extensions", ExtensionName.dracoMeshCompression],
                        ["bufferView": view, "attributes": ["POSITION": -1]])
        },
        HostileCase(testDescription: "required meshopt", expected: .requiresExtension(["EXT_meshopt_compression"])) {
            $0.declare("EXT_meshopt_compression", required: true)
        },
        HostileCase(testDescription: "PNG claiming 100000×100000", expected: .overBudget) {
            $0.addTexturedMaterial(image: TestImages.pngClaiming(width: 100_000, height: 100_000))
        },
        HostileCase(testDescription: "KTX2 with 2^20 layers", expected: .overBudget) {
            $0.declare(ExtensionName.textureBasisu, required: true)
            $0.addTexturedMaterial(image: TestImages.ktx2(width: 256, height: 256, layers: 1 << 20), mimeType: "image/ktx2")
            $0.set(["textures", 0], ["extensions": [ExtensionName.textureBasisu: ["source": 0]]])
        },
        HostileCase(testDescription: "texture source out of range", expected: .notGLTF) {
            $0.json["textures"] = [["source": 3]]
        },
        HostileCase(testDescription: "animation output count ≠ input count", expected: .notGLTF) {
            $0.addAnimation(times: [0, 1], outputCount: 3)
        },
        HostileCase(testDescription: "animation time not finite", expected: .notGLTF) {
            $0.addAnimation(times: [0, .infinity], outputCount: 2)
        },
        HostileCase(testDescription: "JSON nested past the depth cap", expected: .overBudget) {
            var deep: Any = [String: Any]()
            for _ in 0..<100 { deep = ["a": deep] }
            $0.json["extras"] = deep
        },
        HostileCase(testDescription: "buffer shorter than its byteLength", expected: .notGLTF) {
            $0.set(["buffers", 0, "byteLength"], 4_000)
        },
    ]

    private static var unlimitedElements: Limits {
        var limits = Limits.preview
        limits.maxAccessorElements = .max
        return limits
    }

    private static var tinyDraco: Limits {
        var limits = Limits.preview
        limits.maxDecodedDracoBytes = 32
        return limits
    }
}

extension Fixture {
    /// Appends `accessor` to the accessors; returns its index.
    mutating func appendAccessor(_ accessor: [String: Any]) -> Int {
        let accessors = (json["accessors"] as? [[String: Any]] ?? []) + [accessor]
        json["accessors"] = accessors
        return accessors.count - 1
    }

    /// Adds an animation moving node 0 at `times`, with `outputCount` translations.
    mutating func addAnimation(times: [Float], outputCount: Int, name: String? = nil) {
        var input = Data()
        for time in times { input.appendLE(time.bitPattern) }
        var output = Data()
        for _ in 0..<(outputCount * 3) { output.appendLE(Float(0).bitPattern) }
        let inputView = appendBufferView(input)
        let outputView = appendBufferView(output)
        var accessors = json["accessors"] as! [[String: Any]]
        accessors.append(["bufferView": inputView, "componentType": 5126, "count": times.count, "type": "SCALAR",
                          "min": [0], "max": [1]])
        accessors.append(["bufferView": outputView, "componentType": 5126, "count": outputCount, "type": "VEC3"])
        json["accessors"] = accessors
        var animation: [String: Any] = [
            "samplers": [["input": accessors.count - 2, "output": accessors.count - 1]],
            "channels": [["sampler": 0, "target": ["node": 0, "path": "translation"]]],
        ]
        animation["name"] = name
        json["animations"] = (json["animations"] as? [[String: Any]] ?? []) + [animation]
    }
}

/// Serialized because each case reads the footprint of the whole process: cases running side by
/// side would be charged for each other's allocations.
@Suite(.serialized) struct HostileInput {
    /// Generous, as suites outside this one still run alongside it; a check that materialized a
    /// planted size (8M vertices × 100 primitives, two billion accessor elements, 2^20 texture
    /// layers) would allocate far more.
    private static let footprintCeiling: Int64 = 256 << 20

    @Test(arguments: HostileCase.all)
    func failsWithTheExpectedErrorUnderAMemoryCeiling(_ hostile: HostileCase) throws {
        var fixture = Fixture.triangle()
        hostile.plant(&fixture)
        let glb = fixture.glb()
        let before = try MemoryFootprint.now()
        let kind = try failure(glb, limits: hostile.limits)
        let after = try MemoryFootprint.now()
        #expect(kind == hostile.expected)
        // The peak, not the footprint after: memory freed before returning still counts. The peak
        // is process-wide and never resets, so only a new peak past start + ceiling is this case's;
        // an earlier, higher peak from another test hides growth below it rather than failing here.
        let limit = max(before.peak, before.current + Self.footprintCeiling)
        #expect(after.peak <= limit, "footprint peaked \((after.peak - before.current) >> 20) MiB above its start")
    }

    @Test func eachDefectIsAloneInItsFixture() throws {
        // The untouched triangle passes, so each case fails because of its own defect.
        #expect(try failure(Fixture.triangle().glb()) == nil)
    }

    @Test func dataURILengthIsCheckedBeforeDecoding() throws {
        var fixture = Fixture.triangle()
        // byteLength stays small; the payload is over the budget by its length, and is not base64,
        // so decoding it first would fail the model as `.notGLTF` instead.
        fixture.set(["buffers", 0, "uri"], "data:application/octet-stream;base64," + String(repeating: "!!!!", count: 2_000))
        var limits = Limits.preview
        limits.maxTotalBufferBytes = 1_000
        let gltf = try JSONSerialization.data(withJSONObject: fixture.json)
        #expect(try failure(gltf, name: "model.gltf", limits: limits) == .overBudget)
    }

    @Test func jsonOverTheValueCapFailsBeforeAnyParser() throws {
        // Unterminated, so any parser would fail it as `.notGLTF`: only the byte scan says `.overBudget`.
        let json = #"{"asset":{"version":"2.0"},"nodes":["# + String(repeating: "{},", count: 2_000)
        var limits = Limits.preview
        limits.maxJSONTokens = 1_000
        #expect(try failure(Data(json.utf8), name: "model.gltf", limits: limits) == .overBudget)
    }

    @Test func declaredBufferBytesOverTheLimitFailBeforeAnyRead() throws {
        var fixture = Fixture.triangle()
        fixture.set(["buffers", 0, "byteLength"], 2_000_000_000)
        #expect(try failure(fixture.glb()) == .overBudget)
    }
}
