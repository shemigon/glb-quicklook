import AppKit
import Foundation
import GLBFormat
import GLBRender
import Observation

/// One preview's state: created by its owner (the extension's view controller or a host-app
/// window), which runs `load` in a task and cancels that task when the preview goes away
/// (`PreviewSession` does both).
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

    @ObservationIgnored private let limits: Limits
    @ObservationIgnored private let loader: Loader
    @ObservationIgnored private let prefersReducedMotion: @MainActor () -> Bool
    /// Bumped by every `load`; a result whose token is no longer current is dropped.
    @ObservationIgnored private var generation = 0

    /// - Parameters:
    ///   - load: the loader; `ModelLoader.load` when nil.
    ///   - prefersReducedMotion: read once per successful load; when true, animations don't
    ///     autoplay.
    public init(
        limits: Limits = .preview,
        load: Loader? = nil,
        prefersReducedMotion: @escaping @MainActor () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    ) {
        self.limits = limits
        if let load {
            self.loader = load
        } else {
            self.loader = Self.loadWithModelLoader
        }
        self.prefersReducedMotion = prefersReducedMotion
    }

    /// Loads `url`, replacing whatever was shown. A newer `load` supersedes this one; a cancelled
    /// one returns the preview to `.idle`, never to `.failed`.
    public func load(_ url: URL, folderAccess: URL? = nil) async {
        generation += 1
        let token = generation
        phase = .loading

        let outcome: Result<LoadedModel, ModelLoadError>
        do {
            outcome = .success(try await loader(url, folderAccess, limits))
        } catch {
            outcome = .failure(error)
        }

        guard token == generation else { return }  // a newer load owns the phase
        if Task.isCancelled {
            phase = .idle
            return
        }
        switch outcome {
        case .success(let model):
            let playback = PlaybackController(
                entity: model.entity, clipNames: model.summary.animationNames,
                autoplay: !prefersReducedMotion()
            )
            phase = .loaded(model, playback)
        case .failure(let error):
            if let failure = PreviewFailure(error) {
                Self.log.error("Preview failed: \(String(describing: error), privacy: .public)")
                phase = .failed(failure)
            } else {
                phase = .idle
            }
        }
    }

    /// The phase without entities, for `PreviewPresentation`.
    public var presentationState: PreviewPresentation.State {
        switch phase {
        case .idle: .idle
        case .loading: .loading
        case .loaded(let model, let playback): .loaded(model.summary, clipCount: playback.clips.count)
        case .failed(let failure): .failed(failure)
        }
    }

    private static let log = Log.logger("Preview")

    private static func loadWithModelLoader(
        _ url: URL, folderAccess: URL?, limits: Limits
    ) async throws(ModelLoadError) -> LoadedModel {
        try await ModelLoader.load(url, folderAccess: folderAccess, limits: limits)
    }
}

/// A load failure the UI shows. Has no cancelled case: a cancelled load returns to `.idle`.
public enum PreviewFailure: Equatable, Sendable {
    case unreadable
    /// A buffer file next to a .gltf is missing or can’t be read.
    case resourceUnreadable
    case notGLTF(String)
    case requiresExtension([String])
    case needsFolderAccess
    case externalResourceBlocked
    case overBudget(String)
    case conversionFailed(String)

    /// `nil` for `.cancelled`, which is not a failure.
    public init?(_ error: ModelLoadError) {
        switch error {
        case .unreadable: self = .unreadable
        case .resourceUnreadable: self = .resourceUnreadable
        case .notGLTF(let reason): self = .notGLTF(reason)
        case .requiresExtension(let names): self = .requiresExtension(names)
        case .needsFolderAccess: self = .needsFolderAccess
        case .externalResourceBlocked: self = .externalResourceBlocked
        case .overBudget(let what): self = .overBudget(what)
        case .conversionFailed(let reason): self = .conversionFailed(reason)
        case .cancelled: return nil
        }
    }
}
