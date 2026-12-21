#import <Foundation/Foundation.h>
#import <GLTFKit2/GLTFKit2.h>

NS_ASSUME_NONNULL_BEGIN

/// GLTFKit2's Draco plugin. Register once per process with `+registerWithMaxDecodedBytes:`
/// before any asset is parsed; the cap then holds for every decode in the process.
@interface GLBDracoDecompressor : NSObject <GLTFDracoMeshDecompressor>

+ (void)registerWithMaxDecodedBytes:(size_t)maxDecodedBytes;

@end

NS_ASSUME_NONNULL_END
