import Foundation

/// Every way a model can fail to load. `cancelled` never reaches the UI (see `PreviewFailure`).
public enum ModelLoadError: Error, Equatable, Sendable {
    case unreadable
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
        preconditionFailure("C0 stub: W1")
    }
}
