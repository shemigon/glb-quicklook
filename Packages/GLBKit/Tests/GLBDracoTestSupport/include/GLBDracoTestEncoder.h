#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Test-only: Draco's encoder, so decoder tests feed real encoder output instead of a committed blob.
@interface GLBDracoTestEncoder : NSObject

/// A Draco triangle mesh with one float POSITION attribute (three numbers per point), sequential
/// encoding, no quantization, so positions decode exactly. `positionUniqueId` receives the id a
/// KHR_draco_mesh_compression `attributes` map names. Nil if Draco refuses the mesh.
+ (nullable NSData *)encodePositions:(NSArray<NSNumber *> *)positions
                             indices:(NSArray<NSNumber *> *)indices
                    positionUniqueId:(uint32_t *)positionUniqueId;

@end

NS_ASSUME_NONNULL_END
