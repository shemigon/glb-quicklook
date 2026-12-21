#import <Foundation/Foundation.h>
#import <GLTFKit2/GLTFKit2.h>

NS_ASSUME_NONNULL_BEGIN

/// GLTFKit2's Draco plugin. Register once per process with `+registerWithGLTFKit`, then wrap each
/// parse in `+beginSessionWithMaxDecodedBytes:maxPoints:maxFaces:` and `+endSession` on the thread
/// that parses: GLTFKit2 decodes synchronously inside `+[GLTFAsset assetWithData:options:error:]`,
/// and every decode in the session draws from one budget. A decode outside a session refuses.
///
/// Every failure returns nil. GLTFKit2 then falls back to the primitive's JSON accessors, which
/// have no buffer view, and the converter refuses them.
@interface GLBDracoDecompressor : NSObject <GLTFDracoMeshDecompressor>

/// Makes GLTFKit2 use this class. Idempotent and thread-safe.
+ (void)registerWithGLTFKit;

/// Starts this thread's decode budget: the bytes allocated for decoded attributes and indices, the
/// points and the faces of every primitive decoded until `+endSession`, together. Sessions do not
/// nest; beginning one replaces the thread's current session.
+ (void)beginSessionWithMaxDecodedBytes:(size_t)maxDecodedBytes
                              maxPoints:(size_t)maxPoints
                               maxFaces:(size_t)maxFaces;

/// Ends this thread's session. Returns YES if the session refused a decode for its budget.
+ (BOOL)endSession;

/// Decodes one triangle-mesh primitive against this thread's session, or returns nil. The protocol
/// method calls this; it is public so tests can see the nil the protocol's signature hides.
+ (nullable GLTFPrimitive *)decodePrimitiveFromBufferView:(GLTFBufferView *)bufferView
                                             attributeMap:(NSDictionary<NSString *, NSNumber *> *)attributes;

@end

NS_ASSUME_NONNULL_END
