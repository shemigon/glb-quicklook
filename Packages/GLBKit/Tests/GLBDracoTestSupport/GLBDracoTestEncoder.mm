#import "GLBDracoTestEncoder.h"

#include "draco/compression/encode.h"
#include "draco/mesh/mesh.h"

@implementation GLBDracoTestEncoder

+ (nullable NSData *)encodePositions:(NSArray<NSNumber *> *)positions
                             indices:(NSArray<NSNumber *> *)indices
                    positionUniqueId:(uint32_t *)positionUniqueId {
    if (positions.count % 3 != 0 || indices.count % 3 != 0) {
        return nil;
    }
    const uint32_t pointCount = static_cast<uint32_t>(positions.count / 3);
    draco::Mesh mesh;
    mesh.set_num_points(pointCount);
    draco::GeometryAttribute position;
    position.Init(draco::GeometryAttribute::POSITION, nullptr, 3, draco::DT_FLOAT32, false,
                  sizeof(float) * 3, 0);
    const int attributeId = mesh.AddAttribute(position, true, pointCount);
    for (uint32_t i = 0; i < pointCount; ++i) {
        const float value[3] = {positions[i * 3].floatValue, positions[i * 3 + 1].floatValue,
                                positions[i * 3 + 2].floatValue};
        mesh.attribute(attributeId)->SetAttributeValue(draco::AttributeValueIndex(i), value);
    }
    for (NSUInteger f = 0; f < indices.count / 3; ++f) {
        mesh.AddFace({draco::PointIndex(indices[f * 3].unsignedIntValue),
                      draco::PointIndex(indices[f * 3 + 1].unsignedIntValue),
                      draco::PointIndex(indices[f * 3 + 2].unsignedIntValue)});
    }
    draco::Encoder encoder;
    encoder.SetEncodingMethod(draco::MESH_SEQUENTIAL_ENCODING);
    draco::EncoderBuffer buffer;
    if (!encoder.EncodeMeshToBuffer(mesh, &buffer).ok()) {
        return nil;
    }
    *positionUniqueId = mesh.attribute(attributeId)->unique_id();
    return [NSData dataWithBytes:buffer.data() length:buffer.size()];
}

@end
