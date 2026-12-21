// The logic follows GLTFKit2's SampleDracoPlugin.mm (MIT, Copyright (c) 2021 Warren Moore), with
// every size and index taken from the decoded stream checked before it is used: the stream is
// untrusted and nothing upstream of this plugin validates what it decodes to.
#import "GLBDracoDecompressor.h"

#include <os/log.h>

#include <cstring>
#include <exception>
#include <memory>
#include <new>

#include "draco/compression/decode.h"

namespace {

/// Same subsystem as the Swift `Log`. Only sizes and counts from the stream are logged, never a path.
os_log_t DracoLog() {
    static os_log_t log = os_log_create("com.uptospeed.glblook", "draco");
    return log;
}

/// What the current parse may still decode, across all of its primitives. Thread-local because
/// GLTFKit2 decodes every primitive synchronously inside `+[GLTFAsset assetWithData:options:error:]`,
/// on the thread that called it; a decode on a thread with no session refuses.
struct DecodeSession {
    bool active = false;
    bool exceeded = false;
    size_t bytes = 0;
    size_t points = 0;
    size_t faces = 0;
};
thread_local DecodeSession tSession;

/// Subtracts `amount` from `left`; when it does not fit, leaves `left` alone and marks the session
/// over budget.
bool Take(size_t amount, size_t &left) {
    if (amount > left) {
        tSession.exceeded = true;
        return false;
    }
    left -= amount;
    return true;
}

bool CheckedMultiply(size_t a, size_t b, size_t &out) { return !__builtin_mul_overflow(a, b, &out); }
bool CheckedAdd(size_t a, size_t b, size_t &out) { return !__builtin_add_overflow(a, b, &out); }

GLTFComponentType ComponentTypeForDracoDataType(draco::DataType type) {
    switch (type) {
        case draco::DT_INT8: return GLTFComponentTypeByte;
        case draco::DT_UINT8: return GLTFComponentTypeUnsignedByte;
        case draco::DT_INT16: return GLTFComponentTypeShort;
        case draco::DT_UINT16: return GLTFComponentTypeUnsignedShort;
        case draco::DT_UINT32: return GLTFComponentTypeUnsignedInt;
        case draco::DT_FLOAT32: return GLTFComponentTypeFloat;
        default: return GLTFComponentTypeInvalid;
    }
}

/// A tightly packed copy of one attribute for every point, or nil. Its size is taken from `budget`
/// before anything is allocated.
NSData *CopyPointAttribute(const draco::Mesh &mesh, const draco::PointAttribute &attribute,
                           size_t elementSize, size_t &budget) {
    const size_t pointCount = mesh.num_points();
    size_t dataSize = 0;
    if (!CheckedMultiply(pointCount, elementSize, dataSize) || dataSize == 0) {
        os_log_error(DracoLog(), "Draco attribute size invalid: %zu points x %zu bytes", pointCount, elementSize);
        return nil;
    }
    if (!Take(dataSize, budget)) {
        os_log_error(DracoLog(), "Draco attribute of %zu bytes exceeds the decoded-bytes budget", dataSize);
        return nil;
    }
    const draco::DataBuffer *source = attribute.buffer();
    if (source == nullptr || attribute.byte_offset() < 0 || attribute.byte_stride() <= 0) {
        os_log_error(DracoLog(), "Draco attribute has no buffer or a bad offset/stride");
        return nil;
    }
    if (!attribute.is_mapping_identity() && attribute.indices_map_size() < pointCount) {
        os_log_error(DracoLog(), "Draco attribute index map has %zu entries for %zu points",
                     static_cast<size_t>(attribute.indices_map_size()), pointCount);
        return nil;
    }
    const size_t sourceSize = source->data_size();
    const size_t byteOffset = static_cast<size_t>(attribute.byte_offset());
    const size_t byteStride = static_cast<size_t>(attribute.byte_stride());

    NSMutableData *data = [NSMutableData dataWithLength:dataSize];
    if (data == nil) {
        os_log_error(DracoLog(), "Draco attribute allocation of %zu bytes failed", dataSize);
        return nil;
    }
    uint8_t *destination = static_cast<uint8_t *>(data.mutableBytes);
    for (size_t i = 0; i < pointCount; ++i) {
        const size_t valueIndex = attribute.mapped_index(draco::PointIndex(static_cast<uint32_t>(i))).value();
        size_t position = 0, end = 0;
        if (!CheckedMultiply(valueIndex, byteStride, position) || !CheckedAdd(position, byteOffset, position) ||
            !CheckedAdd(position, elementSize, end) || end > sourceSize) {
            os_log_error(DracoLog(), "Draco attribute value %zu reads past its %zu-byte buffer", i, sourceSize);
            return nil;
        }
        std::memcpy(destination + i * elementSize, source->data() + position, elementSize);
    }
    return data;
}

GLTFAccessor *AccessorForData(NSData *data, GLTFComponentType componentType, GLTFValueDimension dimension,
                              NSInteger count, BOOL normalized) {
    GLTFBuffer *buffer = [[GLTFBuffer alloc] initWithData:data];
    GLTFBufferView *bufferView = [[GLTFBufferView alloc] initWithBuffer:buffer
                                                                 length:(NSInteger)data.length
                                                                 offset:0
                                                                 stride:0];
    return [[GLTFAccessor alloc] initWithBufferView:bufferView
                                             offset:0
                                      componentType:componentType
                                          dimension:dimension
                                              count:count
                                         normalized:normalized];
}

/// Three UInt32 indices per face, or nil. Their size is taken from `budget` first.
GLTFAccessor *IndexAccessorForMesh(const draco::Mesh &mesh, size_t &budget) {
    const size_t faceCount = mesh.num_faces();
    size_t indexCount = 0, dataSize = 0;
    if (!CheckedMultiply(faceCount, 3, indexCount) || !CheckedMultiply(indexCount, sizeof(uint32_t), dataSize) ||
        indexCount > static_cast<size_t>(NSIntegerMax)) {
        os_log_error(DracoLog(), "Draco index size invalid for %zu faces", faceCount);
        return nil;
    }
    if (!Take(dataSize, budget)) {
        os_log_error(DracoLog(), "Draco indices of %zu bytes exceed the decoded-bytes budget", dataSize);
        return nil;
    }
    NSMutableData *data = [NSMutableData dataWithLength:dataSize];
    if (data == nil) {
        os_log_error(DracoLog(), "Draco index allocation of %zu bytes failed", dataSize);
        return nil;
    }
    uint32_t *indices = static_cast<uint32_t *>(data.mutableBytes);
    for (size_t f = 0; f < faceCount; ++f) {
        const draco::Mesh::Face &face = mesh.face(draco::FaceIndex(static_cast<uint32_t>(f)));
        indices[f * 3 + 0] = face[0].value();
        indices[f * 3 + 1] = face[1].value();
        indices[f * 3 + 2] = face[2].value();
    }
    return AccessorForData(data, GLTFComponentTypeUnsignedInt, GLTFValueDimensionScalar,
                           static_cast<NSInteger>(indexCount), NO);
}

GLTFPrimitive *DecodePrimitive(GLTFBufferView *bufferView, NSDictionary<NSString *, NSNumber *> *attributeMap) {
    if (!tSession.active) {
        os_log_error(DracoLog(), "Draco decode refused: no active session on this thread");
        return nil;
    }
    NSData *bufferData = bufferView.buffer.data;
    size_t viewEnd = 0;
    if (bufferData == nil || bufferView.offset < 0 || bufferView.length <= 0 ||
        !CheckedAdd(static_cast<size_t>(bufferView.offset), static_cast<size_t>(bufferView.length), viewEnd) ||
        viewEnd > bufferData.length) {
        os_log_error(DracoLog(), "Draco buffer view out of range: offset %ld, length %ld",
                     static_cast<long>(bufferView.offset), static_cast<long>(bufferView.length));
        return nil;
    }
    draco::DecoderBuffer buffer;
    buffer.Init(static_cast<const char *>(bufferData.bytes) + bufferView.offset,
                static_cast<size_t>(bufferView.length));
    auto typeOrStatus = draco::Decoder::GetEncodedGeometryType(&buffer);
    if (!typeOrStatus.ok()) {
        os_log_error(DracoLog(), "Draco geometry type unreadable: %{public}s", typeOrStatus.status().error_msg());
        return nil;
    }
    if (typeOrStatus.value() != draco::TRIANGULAR_MESH) {
        os_log_error(DracoLog(), "Draco geometry is not a triangular mesh (type %d)",
                     static_cast<int>(typeOrStatus.value()));
        return nil;
    }
    draco::Decoder decoder;
    auto meshOrStatus = decoder.DecodeMeshFromBuffer(&buffer);
    if (!meshOrStatus.ok()) {
        os_log_error(DracoLog(), "Draco mesh decode failed: %{public}s", meshOrStatus.status().error_msg());
        return nil;
    }
    std::unique_ptr<draco::Mesh> mesh = std::move(meshOrStatus).value();
    if (mesh == nullptr || mesh->num_points() == 0 ||
        static_cast<size_t>(mesh->num_points()) > static_cast<size_t>(NSIntegerMax)) {
        os_log_error(DracoLog(), "Draco mesh is empty or too large: %u points",
                     mesh == nullptr ? 0u : static_cast<unsigned>(mesh->num_points()));
        return nil;
    }
    if (!Take(mesh->num_points(), tSession.points)) {
        os_log_error(DracoLog(), "Draco mesh of %u points exceeds the point budget",
                     static_cast<unsigned>(mesh->num_points()));
        return nil;
    }
    if (!Take(mesh->num_faces(), tSession.faces)) {
        os_log_error(DracoLog(), "Draco mesh of %u faces exceeds the face budget",
                     static_cast<unsigned>(mesh->num_faces()));
        return nil;
    }

    size_t &budget = tSession.bytes;
    NSMutableArray<GLTFAttribute *> *attributes = [NSMutableArray arrayWithCapacity:attributeMap.count];
    for (NSString *name in attributeMap) {
        const draco::PointAttribute *attribute = mesh->GetAttributeByUniqueId(attributeMap[name].unsignedIntValue);
        if (attribute == nullptr) {
            os_log_error(DracoLog(), "Draco mesh has no attribute with unique id %u",
                         attributeMap[name].unsignedIntValue);
            return nil;
        }
        const GLTFComponentType componentType = ComponentTypeForDracoDataType(attribute->data_type());
        const int componentCount = attribute->num_components();
        if (componentType == GLTFComponentTypeInvalid || componentCount < 1 || componentCount > 4) {
            os_log_error(DracoLog(), "Draco attribute unsupported: data type %d, %d components",
                         static_cast<int>(attribute->data_type()), componentCount);
            return nil;
        }
        const size_t elementSize = static_cast<size_t>(draco::DataTypeLength(attribute->data_type())) *
                                   static_cast<size_t>(componentCount);
        NSData *data = CopyPointAttribute(*mesh, *attribute, elementSize, budget);
        if (data == nil) {
            return nil;  // CopyPointAttribute logged the reason.
        }
        // GLTFValueDimensionScalar … Vector4 are 1 … 4.
        GLTFAccessor *accessor = AccessorForData(data, componentType, static_cast<GLTFValueDimension>(componentCount),
                                                 static_cast<NSInteger>(mesh->num_points()), attribute->normalized());
        [attributes addObject:[[GLTFAttribute alloc] initWithName:name accessor:accessor]];
    }
    GLTFAccessor *indexAccessor = IndexAccessorForMesh(*mesh, budget);
    if (indexAccessor == nil) {
        return nil;  // IndexAccessorForMesh logged the reason.
    }
    return [[GLTFPrimitive alloc] initWithPrimitiveType:GLTFPrimitiveTypeTriangles
                                             attributes:attributes
                                                indices:indexAccessor];
}

} // namespace

@implementation GLBDracoDecompressor

+ (void)registerWithGLTFKit {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        GLTFAsset.dracoDecompressorClassName = NSStringFromClass([GLBDracoDecompressor class]);
    });
}

+ (void)beginSessionWithMaxDecodedBytes:(size_t)maxDecodedBytes
                              maxPoints:(size_t)maxPoints
                               maxFaces:(size_t)maxFaces {
    tSession = DecodeSession{true, false, maxDecodedBytes, maxPoints, maxFaces};
}

+ (BOOL)endSession {
    const bool exceeded = tSession.exceeded;
    tSession = DecodeSession{};
    return exceeded;
}

+ (nullable GLTFPrimitive *)decodePrimitiveFromBufferView:(GLTFBufferView *)bufferView
                                             attributeMap:(NSDictionary<NSString *, NSNumber *> *)attributes {
    try {
        return DecodePrimitive(bufferView, attributes);
    } catch (const std::exception &e) {
        // Draco's own allocations (std::bad_alloc on a hostile stream) must not unwind through
        // GLTFKit2's Objective-C frames.
        os_log_error(DracoLog(), "Draco decode threw: %{public}s", e.what());
        return nil;
    } catch (...) {
        os_log_error(DracoLog(), "Draco decode threw a non-standard exception");
        return nil;
    }
}

+ (GLTFPrimitive *)newPrimitiveForCompressedBufferView:(GLTFBufferView *)bufferView
                                          attributeMap:(NSDictionary<NSString *, NSNumber *> *)attributes {
    return [self decodePrimitiveFromBufferView:bufferView attributeMap:attributes];
}

@end
