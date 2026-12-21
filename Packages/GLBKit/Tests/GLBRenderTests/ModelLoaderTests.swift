import Foundation
import GLBFormat
import RealityKit
import Testing
@testable import GLBRender

@MainActor
func modelEntityCount(_ entity: Entity) -> Int {
    (entity.components.has(ModelComponent.self) ? 1 : 0) + entity.children.reduce(0) { $0 + modelEntityCount($1) }
}

/// Loads `data` past validation and returns the error, recording an issue if there was none.
@MainActor
func loadError(_ data: Data) async -> ModelLoadError? {
    await #expect(throws: ModelLoadError.self) { try await ModelLoader.convertUnvalidated(data) }
}

@MainActor
func expectConversionFailed(_ data: Data, sourceLocation: SourceLocation = #_sourceLocation) async {
    let error = await loadError(data)
    guard case .conversionFailed = error else {
        Issue.record("expected .conversionFailed, got \(String(describing: error))", sourceLocation: sourceLocation)
        return
    }
}

@MainActor
@Suite struct ModelLoaderTests {
    @Test func validTriangleLoadsOneModelEntityWithItsBounds() async throws {
        let (glb, json) = TestGLB.indexedTriangle()

        let model = try await ModelLoader.convertUnvalidated(glb.encoded(json))

        #expect(modelEntityCount(model.entity) == 1)
        #expect(model.bounds.min == SIMD3(0, 0, 0))
        #expect(model.bounds.max == SIMD3(1, 1, 0))
        #expect(model.summary.renderNotes.isEmpty)
    }

    @Test func indexBeyondVertexCountFailsConversion() async {
        let (glb, json) = TestGLB.indexedTriangle(indices: [0, 1, 3])
        await expectConversionFailed(glb.encoded(json))
    }

    /// Zero positions draw nothing, and are what an undecodable Draco primitive leaves.
    @Test func positionsWithoutBufferViewFailConversion() async {
        var glb = TestGLB()
        let position = glb.addAccessorWithoutData(componentType: 5126, type: "VEC3", count: 3)
        let json = TestGLB.scene(primitive: ["attributes": ["POSITION": position]])
        await expectConversionFailed(glb.encoded(json))
    }

    @Test func texCoordWithoutBufferViewReadsAsZerosAndLoads() async throws {
        var glb = TestGLB()
        let position = glb.addFloats(TestGLB.triangle, type: "VEC3")
        let texCoord = glb.addAccessorWithoutData(componentType: 5126, type: "VEC2", count: 3)
        let json = TestGLB.scene(primitive: ["attributes": ["POSITION": position, "TEXCOORD_1": texCoord]])

        let model = try await ModelLoader.convertUnvalidated(glb.encoded(json))

        #expect(modelEntityCount(model.entity) == 1)
    }

    @Test func morphTargetWithoutBufferViewReadsAsZeroDeltasAndLoads() async throws {
        var glb = TestGLB()
        let position = glb.addFloats(TestGLB.triangle, type: "VEC3")
        let delta = glb.addAccessorWithoutData(componentType: 5126, type: "VEC3", count: 3)
        let primitive: [String: Any] = ["attributes": ["POSITION": position], "targets": [["POSITION": delta]]]
        var json = TestGLB.scene(primitive: primitive)
        json["meshes"] = [["primitives": [primitive], "weights": [0.5]]]

        let model = try await ModelLoader.convertUnvalidated(glb.encoded(json))

        let node = try #require(model.entity.children.first)
        #expect(node.components.has(BlendShapeWeightsComponent.self))
        #expect(model.bounds.max == SIMD3(1, 1, 0))
    }

    /// Sparse positions with no buffer view: the buffer-view reader used to return nothing and the
    /// primitive was dropped without a word.
    @Test func sparsePositionsWithoutBufferViewAreRead() async throws {
        var glb = TestGLB()
        let position = glb.addSparseVec3(count: 3, values: TestGLB.triangle)
        let json = TestGLB.scene(primitive: ["attributes": ["POSITION": position]])

        let model = try await ModelLoader.convertUnvalidated(glb.encoded(json))

        #expect(modelEntityCount(model.entity) == 1)
        #expect(model.bounds.max == SIMD3(1, 1, 0))
    }

    /// One unskinned triangle with JOINTS_0 and WEIGHTS_0, on node 0; `skin` adds a skin whose
    /// one joint is node 1.
    private func triangleWithJoints(_ joint: UInt8, skin: Bool) -> Data {
        var glb = TestGLB()
        let position = glb.addFloats(TestGLB.triangle, type: "VEC3")
        let joints = glb.addJoints(Array(repeating: [joint, 0, 0, 0], count: 3).flatMap { $0 })
        let weights = glb.addFloats(Array(repeating: [1, 0, 0, 0], count: 3).flatMap { $0 }, type: "VEC4")
        var json = TestGLB.scene(primitive: [
            "attributes": ["POSITION": position, "JOINTS_0": joints, "WEIGHTS_0": weights],
        ])
        if skin {
            json["scenes"] = [["nodes": [0, 1]]]
            json["nodes"] = [["mesh": 0, "skin": 0], ["name": "Bone"]]
            json["skins"] = [["joints": [1]]]
        }
        return glb.encoded(json)
    }

    @Test func jointInfluencesOnANodeWithoutASkinAreIgnored() async throws {
        let model = try await ModelLoader.convertUnvalidated(triangleWithJoints(0, skin: false))

        #expect(modelEntityCount(model.entity) == 1)
    }

    @Test func jointIndexWithinTheSkeletonLoads() async throws {
        let model = try await ModelLoader.convertUnvalidated(triangleWithJoints(0, skin: true))

        #expect(modelEntityCount(model.entity) == 1)
    }

    @Test func jointIndexPastTheSkeletonFailsConversion() async {
        await expectConversionFailed(triangleWithJoints(1, skin: true))
    }

    @Test func imageThatCannotBeDecodedIsAMissingResource() async throws {
        var glb = TestGLB()
        let position = glb.addFloats(TestGLB.triangle, type: "VEC3")
        let image = glb.addBufferView(Data("not a png".utf8))
        let json = TestGLB.scene(primitive: ["attributes": ["POSITION": position], "material": 0], extra: [
            "images": [["name": "wood", "bufferView": image, "mimeType": "image/png"]],
            "textures": [["source": 0]],
            "materials": [["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]],
        ])

        let model = try await ModelLoader.convertUnvalidated(glb.encoded(json))

        #expect(modelEntityCount(model.entity) == 1)
        #expect(model.summary.renderNotes == [.resourceMissing("wood")])
    }

    @Test func accessorPastItsBufferViewFailsConversion() async {
        var glb = TestGLB()
        let position = glb.addFloats(TestGLB.triangle, type: "VEC3", count: 4)
        let json = TestGLB.scene(primitive: ["attributes": ["POSITION": position]])
        await expectConversionFailed(glb.encoded(json))
    }

    @Test func attributesWithDifferentCountsFailConversion() async {
        var glb = TestGLB()
        let position = glb.addFloats(TestGLB.triangle, type: "VEC3")
        let normal = glb.addFloats([0, 0, 1, 0, 0, 1], type: "VEC3")
        let json = TestGLB.scene(primitive: ["attributes": ["POSITION": position, "NORMAL": normal]])
        await expectConversionFailed(glb.encoded(json))
    }

    @Test func unknownRequiredExtensionIsNamed() async {
        let extensions = ["extensionsUsed": ["EXT_glblook_unknown"], "extensionsRequired": ["EXT_glblook_unknown"]]
        let (glb, json) = TestGLB.indexedTriangle(extra: extensions)

        let error = await loadError(glb.encoded(json))

        #expect(error == .requiresExtension(["EXT_glblook_unknown"]))
    }

    @Test func noScenesIsNotGLTF() async {
        var (glb, json) = TestGLB.indexedTriangle()
        json["scene"] = nil
        json["scenes"] = nil

        let error = await loadError(glb.encoded(json))

        #expect(error == .notGLTF("no scene"))
    }

    @Test func noDefaultSceneShowsTheFirstScene() async throws {
        var (glb, json) = TestGLB.indexedTriangle()
        json["scene"] = nil

        let model = try await ModelLoader.convertUnvalidated(glb.encoded(json))

        #expect(modelEntityCount(model.entity) == 1)
    }

    @Test func bytesThatAreNotGLBAreNotGLTF() async {
        let error = await loadError(Data("not a model".utf8))
        guard case .notGLTF = error else {
            Issue.record("expected .notGLTF, got \(String(describing: error))")
            return
        }
    }

    @Test func cancellationBeforeConversionIsCancelled() async {
        let (glb, json) = TestGLB.indexedTriangle()
        let data = glb.encoded(json)

        // Its own task: cancelling the test's task would end the test as cancelled, unchecked.
        let load = Task { @MainActor in
            _ = try await ModelLoader.convert(limits: .preview) { () throws(ModelLoadError) -> ModelLoader.ValidatedBytes in
                withUnsafeCurrentTask { $0?.cancel() }
                return ModelLoader.ValidatedBytes(data: data, summary: ModelSummary(fileName: "test.glb"))
            }
        }

        let error = await #expect(throws: ModelLoadError.self) { try await load.value }

        #expect(error == .cancelled)
    }

    @Test func extensionNamesAreReadFromGLTFKit2sMessage() {
        let message = "Asset contains unsupported required extensions: (\n    EXT_a,\n    \"KHR_b-c\"\n)"
        #expect(ModelLoader.extensionNames(inUnsupportedExtensionMessage: message) == ["EXT_a", "KHR_b-c"])
        #expect(ModelLoader.extensionNames(inUnsupportedExtensionMessage: "no list").isEmpty)
    }
}

/// `load` end to end, from a `.gltf` on disk whose buffer is a separate file.
@MainActor
@Suite struct ModelLoaderExternalBufferTests {
    /// A temporary folder holding `model/scene.gltf`, whose buffer is `bufferURI`, and the
    /// triangle's bytes both at `model/triangle.bin` and at `triangle.bin` beside `model`.
    private struct Folder {
        let root: URL
        let modelFolder: URL
        let model: URL

        init(bufferURI: String) throws {
            root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            modelFolder = root.appending(path: "model", directoryHint: .isDirectory)
            model = modelFolder.appending(path: "scene.gltf")
            try FileManager.default.createDirectory(at: modelFolder, withIntermediateDirectories: true)
            let (glb, json) = TestGLB.indexedTriangle()
            try glb.bin.write(to: modelFolder.appending(path: "triangle.bin"))
            try glb.bin.write(to: root.appending(path: "triangle.bin"))
            try glb.gltf(json, bufferURI: bufferURI).write(to: model)
        }

        func remove() {
            // A leftover temporary folder costs nothing and is not what these tests check.
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// Fixed, so the result does not depend on the OS running the tests.
    private let capabilities = Capabilities.current(
        os: OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
    )

    @Test func bufferOutsideTheModelFolderIsBlockedEvenInsideTheGrant() async throws {
        let folder = try Folder(bufferURI: "../triangle.bin")
        defer { folder.remove() }

        await #expect(throws: ModelLoadError.externalResourceBlocked) {
            _ = try await ModelLoader.load(folder.model, folderAccess: folder.root, limits: .preview,
                                           capabilities: capabilities)
        }
    }

    @Test func siblingBufferWithoutAFolderGrantNeedsFolderAccess() async throws {
        let folder = try Folder(bufferURI: "triangle.bin")
        defer { folder.remove() }

        await #expect(throws: ModelLoadError.needsFolderAccess) {
            _ = try await ModelLoader.load(folder.model, folderAccess: nil, limits: .preview,
                                           capabilities: capabilities)
        }
    }

    @Test func siblingBufferWithAFolderGrantLoads() async throws {
        let folder = try Folder(bufferURI: "triangle.bin")
        defer { folder.remove() }

        let model = try await ModelLoader.load(folder.model, folderAccess: folder.modelFolder, limits: .preview,
                                               capabilities: capabilities)

        #expect(modelEntityCount(model.entity) == 1)
        #expect(model.summary.fileName == "scene.gltf")
    }
}
