#import "GLBDracoDecompressor.h"

#include "draco/compression/decode.h"

@implementation GLBDracoDecompressor

+ (void)registerWithMaxDecodedBytes:(size_t)maxDecodedBytes {
    // C0 stub: W2
}

+ (GLTFPrimitive *)newPrimitiveForCompressedBufferView:(GLTFBufferView *)bufferView
                                          attributeMap:(NSDictionary<NSString *, NSNumber *> *)attributes {
    // C0 stub: W2. Returning nil makes the converter treat the primitive as undecodable.
    return nil;
}

@end
