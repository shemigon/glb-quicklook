import Foundation

/// A glTF file that passed every structural check, re-encoded as one self-contained GLB with no
/// `uri` anywhere: every buffer merged into the BIN chunk, every image moved into a buffer view.
/// The only input the converter accepts, so nothing downstream ever resolves a path.
public struct ValidatedGLTF: Sendable {
    public let data: Data
    public let summary: ModelSummary

    /// - Parameter folderAccess: a folder the caller may read external resources from (the host
    ///   app's open-panel grant). `nil` in the extensions: external resources then fail with
    ///   `.needsFolderAccess`.
    public init(
        contentsOf url: URL, folderAccess: URL?, limits: Limits, capabilities: Capabilities
    ) throws(ModelLoadError) {
        preconditionFailure("C0 stub: W1")
    }
}
