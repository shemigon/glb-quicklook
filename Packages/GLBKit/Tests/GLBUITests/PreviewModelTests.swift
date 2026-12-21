import Foundation
import GLBFormat
import GLBRender
import Testing
@testable import GLBUI

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PreviewModelTests {
    let loader = ControlledLoader()

    func makeModel(reduceMotion: Bool = false) -> PreviewModel {
        PreviewModel(limits: .thumbnail, load: loader.load, prefersReducedMotion: { reduceMotion })
    }

    @Test func loadGoesFromIdleThroughLoadingToLoaded() async throws {
        let model = makeModel()
        #expect(model.presentationState == .idle)

        let folder = URL(fileURLWithPath: "/Models")
        let load = Task { await model.load(Fixtures.url, folderAccess: folder) }
        let call = try await loader.nextCall()
        #expect(model.presentationState == .loading)
        #expect(call.url == Fixtures.url)
        #expect(call.folderAccess == folder)
        #expect(call.limits == .thumbnail)

        call.succeed(try Fixtures.model())
        await load.finish()
        #expect(model.presentationState == .loaded(Fixtures.summary(), clipCount: 0))
    }

    @Test(arguments: PreviewFailure.samplesByLoadError)
    func loadErrorFailsWithItsPreviewFailure(error: ModelLoadError, expected: PreviewFailure) async throws {
        let model = makeModel()
        let load = Task { await model.load(Fixtures.url) }
        try await loader.nextCall().fail(error)
        await load.finish()
        #expect(model.presentationState == .failed(expected))
    }

    @Test func cancelledErrorReturnsToIdleNotFailed() async throws {
        let model = makeModel()
        let load = Task { await model.load(Fixtures.url) }
        try await loader.nextCall().fail(.cancelled)
        await load.finish()
        #expect(model.presentationState == .idle)
    }

    @Test func newerLoadSupersedesAPendingOne() async throws {
        let model = makeModel()
        let first = Task { await model.load(Fixtures.url) }
        let firstCall = try await loader.nextCall()
        let second = Task { await model.load(URL(fileURLWithPath: "/Models/Other.glb")) }
        let secondCall = try await loader.nextCall()

        firstCall.succeed(try Fixtures.model())
        await first.finish()
        #expect(model.presentationState == .loading)

        secondCall.fail(.unreadable)
        await second.finish()
        #expect(model.presentationState == .failed(.unreadable))
    }

    @Test func staleResultAfterTheNewerLoadFinishedIsIgnored() async throws {
        let model = makeModel()
        let first = Task { await model.load(Fixtures.url) }
        let firstCall = try await loader.nextCall()
        let second = Task { await model.load(Fixtures.url) }
        let secondCall = try await loader.nextCall()

        secondCall.succeed(try Fixtures.model())
        await second.finish()
        firstCall.fail(.unreadable)
        await first.finish()
        #expect(model.presentationState == .loaded(Fixtures.summary(), clipCount: 0))
    }

    @Test func cancelledTaskReturnsToIdleAndIgnoresALateSuccess() async throws {
        // A loader that finishes despite the cancellation, as a conversion past its last
        // cancellation check does.
        let loader = ControlledLoader(honorsCancellation: false)
        let model = PreviewModel(load: loader.load, prefersReducedMotion: { false })
        let load = Task { await model.load(Fixtures.url) }
        let call = try await loader.nextCall()
        load.cancel()
        call.succeed(try Fixtures.model())
        await load.finish()
        #expect(model.presentationState == .idle)
    }

    @Test func eachLoadGetsAFreshPlaybackController() async throws {
        let model = makeModel()
        let first = try await loadModel(model, clipSeconds: [1, 2])
        first.select(first.clips[1])

        let second = try await loadModel(model, clipSeconds: [1, 2])
        #expect(second !== first)
        #expect(second.selectedClip == second.clips.first)
    }

    @Test func loadedModelAutoplaysItsFirstClip() async throws {
        let playback = try await loadModel(makeModel(reduceMotion: false), clipSeconds: [1])
        #expect(playback.isPlaying)
    }

    @Test func reduceMotionLoadsWithoutPlaying() async throws {
        let playback = try await loadModel(makeModel(reduceMotion: true), clipSeconds: [1])
        #expect(playback.clips.count == 1)
        #expect(!playback.isPlaying)
    }

    private func loadModel(_ model: PreviewModel, clipSeconds: [Double]) async throws -> PlaybackController {
        let load = Task { await model.load(Fixtures.url) }
        try await loader.nextCall().succeed(try Fixtures.model(clipSeconds: clipSeconds))
        await load.finish()
        return try #require(model.phase.playback)
    }
}

extension PreviewModel.Phase {
    var playback: PlaybackController? {
        if case .loaded(_, let playback) = self { playback } else { nil }
    }
}

@Suite struct PreviewFailureTests {
    @Test func cancelledIsNotAFailure() {
        #expect(PreviewFailure(.cancelled) == nil)
    }
}
