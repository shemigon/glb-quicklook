import Foundation

/// Resolves and reads the external resources a `.gltf` names, confined to one granted folder.
public enum ResourceConfinement {
    /// The file a relative URI reference names inside `folder`, or `.externalResourceBlocked`
    /// for anything that is not a plain relative path that stays inside it.
    public static func resolve(_ uri: String, in folder: URL) throws(ModelLoadError) -> URL {
        preconditionFailure("C0 stub: W1")
    }

    /// Reads at most `maxBytes` of a confined regular file, never following a symlink.
    public static func read(_ uri: String, in folder: URL, maxBytes: Int) throws(ModelLoadError) -> Data {
        preconditionFailure("C0 stub: W1")
    }
}
