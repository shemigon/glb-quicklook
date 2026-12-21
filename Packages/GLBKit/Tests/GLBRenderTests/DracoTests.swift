import Foundation
import GLBDraco
import GLBDracoTestSupport
import GLBFormat
import GLTFKit2
import Testing
@testable import GLBRender

private func encodedTriangle() throws -> (data: Data, positionId: UInt32) {
    var positionId: UInt32 = 0
    let positions = TestGLB.triangle.map { NSNumber(value: $0) }
    let data = try #require(GLBDracoTestEncoder.encodePositions(positions, indices: [0, 1, 2], positionUniqueId: &positionId))
    return (data, positionId)
}

/// What one decoded triangle costs a session: 3 float3 positions + 3 UInt32 indices.
private let triangleBytes = 36 + 12

/// A GLB with one mesh of `primitives` copies of the Draco-compressed `draco`, as a Draco exporter
/// writes it: the JSON accessors have no buffer views.
private func dracoGLB(_ draco: Data, positionId: UInt32, primitives: Int = 1) -> Data {
    var glb = TestGLB()
    let view = glb.addBufferView(draco)
    let position = glb.addAccessorWithoutData(componentType: 5126, type: "VEC3", count: 3)
    let indices = glb.addAccessorWithoutData(componentType: 5125, type: "SCALAR", count: 3)
    let primitive: [String: Any] = [
        "attributes": ["POSITION": position], "indices": indices,
        "extensions": ["KHR_draco_mesh_compression": ["bufferView": view, "attributes": ["POSITION": positionId]]],
    ]
    var json = TestGLB.scene(
        primitive: primitive,
        extra: ["extensionsUsed": ["KHR_draco_mesh_compression"], "extensionsRequired": ["KHR_draco_mesh_compression"]]
    )
    json["meshes"] = [["primitives": Array(repeating: primitive, count: primitives)]]
    return glb.encoded(json)
}

private func bufferView(_ data: Data) -> GLTFBufferView {
    GLTFBufferView(buffer: GLTFBuffer(data: data), length: data.count, offset: 0, stride: 0)
}

/// Decodes `view` once per entry of `count` inside one session; returns each result and whether the
/// session ran over its budget. Synchronous, so the whole session stays on one thread.
private func decodeInOneSession(
    _ view: GLTFBufferView, positionId: UInt32, times count: Int,
    bytes: Int = 1 << 20, points: Int = 1 << 20, faces: Int = 1 << 20
) -> (primitives: [GLTFPrimitive?], overBudget: Bool) {
    GLBDracoDecompressor.beginSession(withMaxDecodedBytes: bytes, maxPoints: points, maxFaces: faces)
    let primitives = (0..<count).map { _ in
        GLBDracoDecompressor.decodePrimitive(from: view, attributeMap: ["POSITION": NSNumber(value: positionId)])
    }
    return (primitives, GLBDracoDecompressor.endSession())
}

@MainActor
@Suite struct DracoLoadingTests {
    @Test func dracoTriangleLoads() async throws {
        let (draco, positionId) = try encodedTriangle()

        let model = try await ModelLoader.convertUnvalidated(dracoGLB(draco, positionId: positionId))

        #expect(modelEntityCount(model.entity) == 1)
        #expect(model.bounds.min == SIMD3(0, 0, 0))
        #expect(model.bounds.max == SIMD3(1, 1, 0))
    }

    @Test func undecodableDracoDataFailsConversion() async {
        let garbage = Data((0..<64).map { UInt8(truncatingIfNeeded: $0 &* 37) })
        await expectConversionFailed(dracoGLB(garbage, positionId: 0))
    }

    /// Each primitive fits the decode limit; the two together do not. A per-primitive budget would
    /// let N primitives decode N times the limit.
    @Test func primitivesTogetherOverTheDecodeBudgetAreOverBudget() async throws {
        let (draco, positionId) = try encodedTriangle()
        var limits = Limits.preview
        limits.maxDecodedDracoBytes = triangleBytes * 2 - 1

        let fits = try await ModelLoader.convertUnvalidated(dracoGLB(draco, positionId: positionId), limits: limits)
        let error = await #expect(throws: ModelLoadError.self) {
            try await ModelLoader.convertUnvalidated(dracoGLB(draco, positionId: positionId, primitives: 2), limits: limits)
        }

        #expect(modelEntityCount(fits.entity) == 1)
        guard case .overBudget = error else {
            Issue.record("expected .overBudget, got \(String(describing: error))")
            return
        }
    }
}

@Suite struct GLBDracoDecompressorTests {
    @Test func decodesWithinTheBudget() throws {
        let (draco, positionId) = try encodedTriangle()

        let (primitives, overBudget) = decodeInOneSession(bufferView(draco), positionId: positionId, times: 1)

        let primitive = try #require(primitives[0])
        #expect(primitive.attribute(forName: "POSITION")?.accessor.count == 3)
        #expect(primitive.indices?.count == 3)
        #expect(!overBudget)
    }

    @Test(arguments: [
        ("bytes", triangleBytes * 2 - 1, 1 << 20, 1 << 20),
        ("points", 1 << 20, 5, 1 << 20),
        ("faces", 1 << 20, 1 << 20, 1),
    ])
    func secondDecodeOverTheSessionBudgetIsRefused(_ label: String, bytes: Int, points: Int, faces: Int) throws {
        let (draco, positionId) = try encodedTriangle()

        let (primitives, overBudget) = decodeInOneSession(
            bufferView(draco), positionId: positionId, times: 2, bytes: bytes, points: points, faces: faces
        )

        #expect(primitives[0] != nil, "\(label)")
        #expect(primitives[1] == nil, "\(label)")
        #expect(overBudget, "\(label)")
    }

    @Test func aNewSessionStartsWithAFullBudget() throws {
        let (draco, positionId) = try encodedTriangle()

        let first = decodeInOneSession(bufferView(draco), positionId: positionId, times: 1, bytes: triangleBytes)
        let second = decodeInOneSession(bufferView(draco), positionId: positionId, times: 1, bytes: triangleBytes)

        #expect(first.primitives[0] != nil)
        #expect(second.primitives[0] != nil)
    }

    @Test func decodeOutsideASessionIsRefused() throws {
        let (draco, positionId) = try encodedTriangle()
        _ = GLBDracoDecompressor.endSession()

        let primitive = GLBDracoDecompressor.decodePrimitive(
            from: bufferView(draco), attributeMap: ["POSITION": NSNumber(value: positionId)]
        )

        #expect(primitive == nil)
    }

    @Test func refusesAnAttributeIdTheStreamLacks() throws {
        let (draco, positionId) = try encodedTriangle()

        let (primitives, overBudget) = decodeInOneSession(bufferView(draco), positionId: positionId + 7, times: 1)

        #expect(primitives[0] == nil)
        #expect(!overBudget)
    }

    @Test func refusesGarbage() {
        let (primitives, _) = decodeInOneSession(bufferView(Data(repeating: 0xA5, count: 256)), positionId: 0, times: 1)
        #expect(primitives[0] == nil)
    }

    @Test func refusesABufferViewPastItsBuffer() throws {
        let (draco, positionId) = try encodedTriangle()
        let view = GLTFBufferView(buffer: GLTFBuffer(data: draco), length: draco.count + 1, offset: 0, stride: 0)

        let (primitives, _) = decodeInOneSession(view, positionId: positionId, times: 1)

        #expect(primitives[0] == nil)
    }

    @Test func registrationMakesGLTFKit2UseThePlugin() {
        DracoRegistration.register()
        DracoRegistration.register()

        #expect(GLTFAsset.dracoDecompressorClassName == "GLBDracoDecompressor")
    }
}
