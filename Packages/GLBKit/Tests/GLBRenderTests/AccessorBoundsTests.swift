import Foundation
import GLTFKit2
import Testing
@testable import GLTFConverter

/// `checkReadable` guards every read the converter makes, including the ones GLTFKit2's
/// `GLTFPackedDataForAccessor` makes without checking.
@Suite struct AccessorBoundsTests {
    private func view(bytes: Int, offset: Int = 0, length: Int? = nil, stride: Int = 0) -> GLTFBufferView {
        GLTFBufferView(buffer: GLTFBuffer(data: Data(count: bytes)), length: length ?? bytes - offset,
                       offset: offset, stride: stride)
    }

    private func vec3(_ view: GLTFBufferView?, offset: Int = 0, count: Int) -> GLTFAccessor {
        GLTFAccessor(bufferView: view, offset: offset, componentType: .float, dimension: .vector3,
                     count: count, normalized: false)
    }

    @Test func accessorFillingItsViewExactlyIsReadable() throws {
        try vec3(view(bytes: 36), count: 3).checkReadable()
        try vec3(view(bytes: 64, offset: 4, stride: 16), offset: 4, count: 3).checkReadable() // 4 + 4 + 2*16 + 12 = 52
    }

    @Test(arguments: [
        ("one element too many", 4, 0, 0, 36, 0, "accessor outside buffer view"),
        ("offset pushes the last element out", 3, 4, 0, 36, 0, "accessor outside buffer view"),
        ("stride pushes the last element out", 3, 0, 16, 40, 0, "accessor outside buffer view"),
        ("count overflows the byte arithmetic", Int.max / 2, 0, 0, 36, 0, "accessor outside buffer view"),
        ("view longer than its buffer", 3, 0, 0, 36, 4, "buffer view outside buffer"),
    ])
    func outOfBoundsAccessorIsRefused(
        _ label: String, count: Int, accessorOffset: Int, stride: Int, bytes: Int, extraViewLength: Int,
        reason: String
    ) {
        let bufferView = view(bytes: bytes, length: bytes + extraViewLength, stride: stride)
        #expect(throws: GLTFConverterError.invalidAccessor(reason), "\(label)") {
            try vec3(bufferView, offset: accessorOffset, count: count).checkReadable()
        }
    }

    /// The spec reads it as zeros; refusing it failed whole valid models.
    @Test func accessorWithNeitherBufferViewNorSparseDataReadsAsZeros() throws {
        let accessor = vec3(nil, count: 3)

        try accessor.checkReadable()

        #expect(accessor.readsAsZeros)
        #expect(try packedFloat3Array(for: accessor) == Array(repeating: .zero, count: 3))
    }

    @Test func sparseIndexBeyondCountIsRefused() throws {
        func sparse(index: UInt8) -> GLTFAccessor {
            let indices = GLTFBufferView(buffer: GLTFBuffer(data: Data([index])), length: 1, offset: 0, stride: 0)
            let accessor = vec3(nil, count: 3)
            accessor.sparse = GLTFSparseStorage(values: view(bytes: 12), valueOffset: 0, indices: indices,
                                                indexOffset: 0, indexComponentType: .unsignedByte, count: 1)
            return accessor
        }
        try sparse(index: 2).checkReadable()
        #expect(throws: GLTFConverterError.invalidAccessor("sparse index out of range")) {
            try sparse(index: 3).checkReadable()
        }
    }

    @Test func primitiveWithDifferingAttributeCountsIsRefused() {
        let primitive = GLTFPrimitive(primitiveType: .triangles, attributes: [
            GLTFAttribute(name: "POSITION", accessor: vec3(view(bytes: 36), count: 3)),
            GLTFAttribute(name: "NORMAL", accessor: vec3(view(bytes: 24), count: 2)),
        ])
        #expect(throws: GLTFConverterError.invalidPrimitive("attribute counts differ")) {
            try primitive.checkedVertexCount()
        }
    }
}
