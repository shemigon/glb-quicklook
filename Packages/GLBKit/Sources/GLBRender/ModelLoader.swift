import Foundation
import GLBFormat

/// The single entry from a file to a `LoadedModel`, for every target: validates off the main
/// actor (`ValidatedGLTF`), then converts on it, checking cancellation between steps.
public enum ModelLoader {
    @MainActor
    public static func load(
        _ url: URL, folderAccess: URL?, limits: Limits
    ) async throws(ModelLoadError) -> LoadedModel {
        preconditionFailure("C0 stub: W2")
    }
}
