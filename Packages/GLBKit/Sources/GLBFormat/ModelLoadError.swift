import Foundation

/// Every way a model can fail to load. `cancelled` never reaches the UI (see `PreviewFailure`).
/// The `String` payloads are diagnostics for logs and tests; the user-facing text never shows them,
/// and they never hold a path, because logs print them `.public`.
public enum ModelLoadError: Error, Equatable, Sendable {
    /// The model file itself.
    case unreadable
    /// A file beside a `.gltf` that one of its buffers names; the payload is the errno.
    case resourceUnreadable(String)
    case notGLTF(String)
    case requiresExtension([String])
    case needsFolderAccess
    case externalResourceBlocked
    case overBudget(String)
    case conversionFailed(String)
    case cancelled
}

extension ModelLoadError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreadable:
            String(localized: "This file couldn't be read.")
        case .resourceUnreadable:
            String(localized: "A file this model keeps its data in is missing or couldn't be read.")
        case .notGLTF:
            String(localized: "This file isn't a valid glTF model.")
        case .requiresExtension(let names):
            String(localized: "This model needs glTF features GLBLook can't draw: \(names.joined(separator: ", ")).")
        case .needsFolderAccess:
            String(localized: "This glTF keeps its data in separate files. Open it in GLBLook to view it.")
        case .externalResourceBlocked:
            String(localized: "This model refers to files outside its folder or on the internet, which GLBLook doesn't load.")
        case .overBudget:
            String(localized: "This model is too large to preview.")
        case .conversionFailed:
            String(localized: "This model couldn't be displayed.")
        case .cancelled:
            String(localized: "Loading was cancelled.")
        }
    }
}
