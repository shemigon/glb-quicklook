import Foundation
import GLBFormat
import GLBRender
import Observation

/// One preview's state: created by its owner (the extension's view controller or a host-app
/// window), which runs `load` in a task and cancels that task when the preview goes away.
@MainActor
@Observable
public final class PreviewModel {
    public typealias Loader = @MainActor (URL, URL?, Limits) async throws(ModelLoadError) -> LoadedModel

    public enum Phase {
        case idle
        case loading
        case loaded(LoadedModel, PlaybackController)
        case failed(PreviewFailure)
    }

    public private(set) var phase: Phase = .idle

    public init(limits: Limits = .preview, load: Loader? = nil) {
        preconditionFailure("C0 stub: W4")
    }

    public func load(_ url: URL, folderAccess: URL? = nil) async {
        preconditionFailure("C0 stub: W4")
    }
}

/// A load failure the UI shows. Has no cancelled case: a cancelled load returns to `.idle`.
public enum PreviewFailure: Equatable, Sendable {
    case unreadable
    case notGLTF(String)
    case requiresExtension([String])
    case needsFolderAccess
    case externalResourceBlocked
    case overBudget(String)
    case conversionFailed(String)
}
