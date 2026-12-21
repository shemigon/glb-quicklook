import Foundation
import GLBFormat
import GLBRender
import RealityKit
@testable import GLBUI

/// A loader whose calls stay pending until the test answers them. Like `ModelLoader`, a
/// cancelled load fails with `.cancelled`, unless `honorsCancellation` is off so a test can
/// answer a cancelled load late.
@MainActor
final class ControlledLoader {
    @MainActor
    final class Call {
        let url: URL
        let folderAccess: URL?
        let limits: Limits
        private var continuation: CheckedContinuation<Result<LoadedModel, ModelLoadError>, Never>?

        init(
            url: URL, folderAccess: URL?, limits: Limits,
            continuation: CheckedContinuation<Result<LoadedModel, ModelLoadError>, Never>
        ) {
            self.url = url
            self.folderAccess = folderAccess
            self.limits = limits
            self.continuation = continuation
        }

        func succeed(_ model: LoadedModel) { reply(.success(model)) }
        func fail(_ error: ModelLoadError) { reply(.failure(error)) }

        private func reply(_ result: Result<LoadedModel, ModelLoadError>) {
            continuation?.resume(returning: result)
            continuation = nil
        }
    }

    private let honorsCancellation: Bool
    private var issued: [Int: Call] = [:]
    private var unclaimed: [Call] = []
    private var waiter: CheckedContinuation<Result<Call, CancellationError>, Never>?

    init(honorsCancellation: Bool = true) {
        self.honorsCancellation = honorsCancellation
    }

    var load: PreviewModel.Loader {
        { url, folderAccess, limits throws(ModelLoadError) in
            let id = self.issued.count
            let result = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    self.arrive(
                        Call(url: url, folderAccess: folderAccess, limits: limits, continuation: continuation),
                        id: id
                    )
                }
            } onCancel: {
                Task { @MainActor in self.cancelCall(id) }
            }
            return try result.get()
        }
    }

    /// The next call the model makes, in order; suspends until it arrives. Throws when the test
    /// is cancelled (its time limit), so a call that never comes fails the test instead of
    /// hanging the run.
    func nextCall() async throws -> Call {
        if !unclaimed.isEmpty { return unclaimed.removeFirst() }
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { waiter = $0 }
        } onCancel: {
            Task { @MainActor in self.abandonWaiter() }
        }
        return try result.get()
    }

    private func arrive(_ call: Call, id: Int) {
        issued[id] = call
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: .success(call))
        } else {
            unclaimed.append(call)
        }
    }

    private func cancelCall(_ id: Int) {
        guard honorsCancellation else { return }
        issued[id]?.fail(.cancelled)
    }

    private func abandonWaiter() {
        waiter?.resume(returning: .failure(CancellationError()))
        waiter = nil
    }
}

extension Task where Success == Void, Failure == Never {
    /// Awaits the task, cancelling it if the test is cancelled, so a stuck load can't outlive
    /// the test's time limit.
    func finish() async {
        await withTaskCancellationHandler {
            await value
        } onCancel: {
            cancel()
        }
    }
}

extension PreviewFailure {
    /// One of each failure, beside the load error that produces it.
    static let samplesByLoadError: [(ModelLoadError, PreviewFailure)] = [
        (.unreadable, .unreadable),
        (.resourceUnreadable("x"), .resourceUnreadable),
        (.notGLTF("x"), .notGLTF("x")),
        (.requiresExtension(["KHR_x"]), .requiresExtension(["KHR_x"])),
        (.needsFolderAccess, .needsFolderAccess),
        (.externalResourceBlocked, .externalResourceBlocked),
        (.overBudget("x"), .overBudget("x")),
        (.conversionFailed("x"), .conversionFailed("x")),
    ]

    static let samples = samplesByLoadError.map(\.1)
}

@MainActor
enum Fixtures {
    static let url = URL(fileURLWithPath: "/Models/Box.glb")

    static func summary(
        fileName: String = "Box.glb", vertexCount: Int = 24, animationNames: [String] = [],
        renderNotes: [ModelSummary.RenderNote] = []
    ) -> ModelSummary {
        ModelSummary(
            fileName: fileName, meshCount: 1, primitiveCount: 1, triangleCount: 12,
            vertexCount: vertexCount, materialCount: 1, nodeCount: 1, animationNames: animationNames,
            renderNotes: renderNotes
        )
    }

    /// A unit box with one clip per entry of `clipSeconds` in its `availableAnimations`.
    static func model(clipSeconds: [Double] = [], clipNames: [String] = []) throws -> LoadedModel {
        let entity = ModelEntity(mesh: .generateBox(size: 1))
        for animation in try animations(clipSeconds) {
            animation.store(in: entity)
        }
        return LoadedModel(
            entity: entity, summary: summary(animationNames: clipNames),
            framing: Framing(
                boundsMin: SIMD3(repeating: -0.5), boundsMax: SIMD3(repeating: 0.5),
                verticalFieldOfViewDegrees: 40
            )
        )
    }

    static func animations(_ clipSeconds: [Double]) throws -> [AnimationResource] {
        try clipSeconds.map { seconds in
            try AnimationResource.generate(with: FromToByAnimation<Transform>(
                from: Transform(), to: Transform(pitch: 0, yaw: .pi, roll: 0),
                duration: seconds, bindTarget: .transform
            ))
        }
    }
}
