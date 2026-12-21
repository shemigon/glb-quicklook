import Foundation
import GLBFormat

/// What a preview shows for a phase: which surface, which overlays and which controls. Pure, so
/// every combination is testable without RealityKit.
public struct PreviewPresentation: Equatable, Sendable {
    /// `PreviewModel.Phase` without its entities.
    public enum State: Equatable, Sendable {
        case idle
        case loading
        case loaded(ModelSummary, clipCount: Int)
        case failed(PreviewFailure)
    }

    public enum Content: Equatable, Sendable {
        case nothing
        /// The view shows a spinner once loading has lasted `PreviewPresentation.spinnerDelay`.
        case loading
        case scene
        case message(PreviewFailure)
    }

    public static let spinnerDelay = Duration.milliseconds(300)

    public let content: Content
    /// Over the scene when the model draws nothing.
    public let emptyGeometryNotice: Notice?
    /// The bottom control bar (reset view, info, approximate-render indicator) shows with the scene.
    public let showsControlBar: Bool
    public let showsPlaybackControls: Bool
    /// What the "Approximate render" indicator explains; nil when the render is faithful.
    public let approximateRenderNotes: [String]?

    public init(_ state: State) {
        switch state {
        case .idle:
            self.init(content: .nothing)
        case .loading:
            self.init(content: .loading)
        case .failed(let failure):
            self.init(content: .message(failure))
        case .loaded(let summary, let clipCount):
            self.init(
                content: .scene,
                emptyGeometryNotice: summary.hasGeometry ? nil : .noGeometry,
                showsPlaybackControls: clipCount > 0,
                approximateRenderNotes: summary.isApproximate ? summary.renderNotes.map(Self.text) : nil
            )
        }
    }

    private init(
        content: Content, emptyGeometryNotice: Notice? = nil, showsPlaybackControls: Bool = false,
        approximateRenderNotes: [String]? = nil
    ) {
        self.content = content
        self.emptyGeometryNotice = emptyGeometryNotice
        self.showsControlBar = content == .scene
        self.showsPlaybackControls = showsPlaybackControls
        self.approximateRenderNotes = approximateRenderNotes
    }

    public struct Notice: Equatable, Sendable {
        public let title: String
        public let detail: String

        static let noGeometry = Notice(
            title: "This file has no visible geometry",
            detail: "It may hold only cameras, lights, or animation data."
        )
    }

    static func text(for note: ModelSummary.RenderNote) -> String {
        switch note {
        case .extensionApproximated(let name): "\(name) is drawn approximately."
        case .resourceMissing(let name): "\(name) couldn't be loaded."
        case .animationSkipped(let name): "The animation “\(name)” can't be played."
        }
    }

    /// The VoiceOver value of the scene: a short summary of what the model holds.
    public static func accessibilitySummary(of summary: ModelSummary) -> String {
        var parts = [
            count(summary.triangleCount, "triangle"),
            count(summary.materialCount, "material"),
        ]
        if !summary.animationNames.isEmpty {
            parts.append(count(summary.animationNames.count, "animation"))
        }
        return parts.joined(separator: ", ")
    }

    private static func count(_ value: Int, _ noun: String) -> String {
        "\(value.formatted()) \(value == 1 ? noun : noun + "s")"
    }
}

/// How the host lets someone give a model access to its folder. Only the app can: it asks for
/// the folder. The Quick Look extension offers none.
public enum FolderAccessRecovery: Equatable, Sendable {
    case chooseFolder

    public var title: String {
        switch self {
        case .chooseFolder: "Choose Folder…"
        }
    }
}

/// The message for a failed load: one per failure case, in the user's terms.
public struct PreviewMessage: Equatable, Sendable {
    public let title: String
    public let detail: String
    /// A button that fixes the failure; only `.needsFolderAccess` has one.
    public let action: FolderAccessRecovery?

    /// - Parameters:
    ///   - recovery: what the host can do about a missing folder grant; nil when nothing.
    ///   - recoveryFailed: the recovery action ran and failed, so the detail says what to do by
    ///     hand instead; the button stays for another try.
    public init(_ failure: PreviewFailure, recovery: FolderAccessRecovery?, recoveryFailed: Bool = false) {
        action = failure == .needsFolderAccess ? recovery : nil
        switch failure {
        case .unreadable:
            title = "Can’t read this file"
            detail = "It may have moved, or GLBLook may not have permission to read it."
        case .resourceUnreadable:
            title = "A file this model needs is missing"
            detail = "This model keeps its data in a separate file next to it, and GLBLook couldn’t read that file. Check that it’s still in the same folder as the model."
        case .notGLTF:
            title = "Not a glTF model"
            detail = "This file isn’t a valid .glb or .gltf file, or it’s damaged."
        case .requiresExtension(let names):
            title = "Uses features GLBLook can’t draw"
            detail = "This model requires \(names.formatted(.list(type: .and))), which GLBLook doesn’t support."
        case .needsFolderAccess:
            title = "Textures and buffers are in separate files"
            detail = Self.folderAccessDetail(recovery: action, recoveryFailed: recoveryFailed)
        case .externalResourceBlocked:
            title = "Refers to files GLBLook won’t read"
            detail = "This model points to files outside its folder or on the web. GLBLook reads only files next to the model."
        case .overBudget:
            title = "Too large to preview"
            detail = "This model is larger than GLBLook can safely preview."
        case .conversionFailed:
            title = "Couldn’t display this model"
            detail = "The file is valid glTF, but GLBLook couldn’t convert it for display."
        }
    }

    private static func folderAccessDetail(recovery: FolderAccessRecovery?, recoveryFailed: Bool) -> String {
        switch (recovery, recoveryFailed) {
        case (.chooseFolder, false):
            "GLBLook needs access to the folder that contains this model to load them."
        case (.chooseFolder, true):
            "That folder doesn’t contain this model. Choose the folder it’s in, or a folder above it."
        case (nil, _):
            "Quick Look can’t read the files next to this model. Open it in GLBLook (Control-click it in Finder, then choose Open With › GLBLook) and allow access to its folder."
        }
    }
}
