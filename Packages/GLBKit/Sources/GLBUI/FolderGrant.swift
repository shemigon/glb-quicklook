import Foundation

/// Path rules for the folder grant that lets a `.gltf` load the files next to it.
public enum FolderGrant {
    /// Whether `folder` is the folder that holds `file`, or a folder above it. Compares resolved
    /// path components, so `/a/b` does not contain `/a/bc/model.gltf`.
    public static func folder(_ folder: URL, contains file: URL) -> Bool {
        let folderComponents = resolved(folder).pathComponents
        let parentComponents = resolved(file.deletingLastPathComponent()).pathComponents
        return parentComponents.starts(with: folderComponents)
    }

    private static func resolved(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }
}
