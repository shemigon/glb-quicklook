import GLBDraco
import GLBFormat

enum DracoRegistration {
    /// Makes GLTFKit2 decode KHR_draco_mesh_compression with `GLBDracoDecompressor`. Idempotent.
    static func register() {
        GLBDracoDecompressor.registerWithGLTFKit()
    }

    /// Runs `parse` with one Draco decode budget, from `limits`, for every primitive it decodes.
    /// The budget is thread-local and GLTFKit2 decodes synchronously on the calling thread, so
    /// `parse` is synchronous: it cannot suspend and resume elsewhere. `overBudget` says whether
    /// the budget refused a decode.
    static func withDecodeBudget<T>(
        _ limits: Limits, _ parse: () throws -> T
    ) -> (result: Result<T, any Error>, overBudget: Bool) {
        GLBDracoDecompressor.beginSession(
            withMaxDecodedBytes: max(0, limits.maxDecodedDracoBytes),
            maxPoints: max(0, limits.maxAccessorElements),
            maxFaces: max(0, limits.maxTriangles)
        )
        let result = Result(catching: parse)
        return (result, GLBDracoDecompressor.endSession())
    }
}
