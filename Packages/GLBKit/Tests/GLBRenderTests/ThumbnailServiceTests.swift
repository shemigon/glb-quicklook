import CoreGraphics
import Foundation
import GLBFormat
import Synchronization
import Testing
@testable import GLBRender

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ThumbnailServiceTests {
    let clock = ManualClock()
    let loader = ControlledLoader()
    let replies = ReplyLog()

    private func makeService(
        maxConcurrentLoads: Int = 2,
        render: @escaping @MainActor @Sendable (String, CGSize, CGFloat) async throws(ThumbnailError) -> CGImage
            = { _, _, _ in makeImage() }
    ) -> ThumbnailService {
        ThumbnailService(
            limits: .thumbnail, maxConcurrentLoads: maxConcurrentLoads, timeout: .seconds(20),
            load: { [loader] url, limits throws(ModelLoadError) in try await loader.load(url, limits) },
            render: render, clock: clock
        )
    }

    private func provide(_ service: ThumbnailService, _ url: URL, size: CGSize = CGSize(width: 256, height: 256)) {
        service.provide(fileURL: url, maximumSize: size, scale: 2, reply: replies.reply(for: url))
    }

    @Test func successRepliesOnceWithTheRenderedImage() async throws {
        let image = makeImage()
        let service = makeService(render: { _, _, _ in image })
        let url = fileURL("a")

        provide(service, url)
        try await yield { loader.started.count == 1 }
        loader.finish(url)
        try await yield { replies.count == 1 }

        let results = replies.results(for: url)
        #expect(results.count == 1)
        #expect(try results[0].get() === image)
    }

    @Test func loadsWithTheGivenLimits() async throws {
        let service = makeService()

        provide(service, fileURL("a"))
        try await yield { loader.started.count == 1 }

        #expect(loader.limits == [.thumbnail])
    }

    @Test func rendersASquareOnTheShorterSideAtTheRequestScale() async throws {
        let rendered = Mutex<[(CGSize, CGFloat)]>([])
        let service = makeService(render: { _, size, scale in
            rendered.withLock { $0.append((size, scale)) }
            return makeImage()
        })
        let url = fileURL("a")

        provide(service, url, size: CGSize(width: 300, height: 200))
        try await yield { loader.started.count == 1 }
        loader.finish(url)
        try await yield { replies.count == 1 }

        let calls = rendered.withLock { $0 }
        #expect(calls.count == 1)
        #expect(calls.first?.0 == CGSize(width: 200, height: 200))
        #expect(calls.first?.1 == 2)
    }

    @Test func loaderFailureRepliesOnceWithTheLoadErrorAndSkipsRendering() async throws {
        let renders = Mutex(0)
        let service = makeService(render: { _, _, _ in
            renders.withLock { $0 += 1 }
            return makeImage()
        })
        let url = fileURL("a")

        provide(service, url)
        try await yield { loader.started.count == 1 }
        loader.finish(url, with: .failure(.notGLTF("bad magic")))
        try await yield { replies.count == 1 }

        #expect(replies.results(for: url).map(\.failure) == [.load(.notGLTF("bad magic"))])
        #expect(renders.withLock { $0 } == 0)
    }

    @Test func renderFailureRepliesOnceWithTheRenderError() async throws {
        let service = makeService(render: { _, _, _ throws(ThumbnailError) in throw .renderFailed("no GPU") })
        let url = fileURL("a")

        provide(service, url)
        try await yield { loader.started.count == 1 }
        loader.finish(url)
        try await yield { replies.count == 1 }

        #expect(replies.results(for: url).map(\.failure) == [.renderFailed("no GPU")])
    }

    @Test func timeoutRepliesOnceAndDropsTheLateResultWhileKeepingTheSlot() async throws {
        let service = makeService(maxConcurrentLoads: 1)
        let slow = fileURL("slow")
        let next = fileURL("next")

        provide(service, slow)
        try await yield { loader.started.count == 1 && clock.sleeperCount == 1 }
        clock.advance(by: .seconds(20))
        try await yield { replies.count == 1 }
        provide(service, next)
        // The next request's timer and the abandoned job's watchdog.
        try await yield { clock.sleeperCount == 2 }
        #expect(loader.started == [slow], "the timed-out load still holds the only slot")

        loader.finish(slow)
        try await yield { loader.started.count == 2 }

        #expect(replies.results(for: slow).map(\.failure) == [.timedOut])
        #expect(replies.results(for: next).isEmpty)
    }

    @Test func abandonedJobWhoseLoadReturnsLateIsNeverRendered() async throws {
        let renders = Mutex(0)
        let service = makeService(maxConcurrentLoads: 1, render: { _, _, _ in
            renders.withLock { $0 += 1 }
            return makeImage()
        })
        let slow = fileURL("slow")
        let next = fileURL("next")

        provide(service, slow)
        try await yield { loader.started.count == 1 && clock.sleeperCount == 1 }
        clock.advance(by: .seconds(20))
        try await yield { replies.count == 1 && clock.sleeperCount == 1 }
        provide(service, next)
        loader.finish(slow)
        try await yield { loader.started.count == 2 }

        #expect(renders.withLock { $0 } == 0)
        #expect(replies.results(for: slow).map(\.failure) == [.timedOut])
    }

    @Test func cancellingAStuckRenderFreesTheSlot() async throws {
        let rendering = Mutex(false)
        let service = makeService(maxConcurrentLoads: 1, render: { _, _, _ throws(ThumbnailError) in
            rendering.withLock { $0 = true }
            do {
                // A GPU that never completes the frame.
                try await awaitCompletion { _ in }
            } catch {
                throw .renderFailed("render: \(error)")
            }
            return makeImage()
        })
        let stuck = fileURL("stuck")
        let next = fileURL("next")

        provide(service, stuck)
        try await yield { loader.started.count == 1 }
        loader.finish(stuck)
        try await yield { rendering.withLock { $0 } }
        clock.advance(by: .seconds(20))
        provide(service, next)
        try await yield { loader.started.count == 2 }

        #expect(replies.results(for: stuck).map(\.failure) == [.timedOut])
    }

    @Test func abandonedJobThatReturnsStopsItsWatchdog() async throws {
        let service = makeService(maxConcurrentLoads: 1)
        let slow = fileURL("slow")

        provide(service, slow)
        try await yield { loader.started.count == 1 && clock.sleeperCount == 1 }
        clock.advance(by: .seconds(20))
        try await yield { replies.count == 1 && clock.sleeperCount == 1 }
        loader.finish(slow)

        try await yield { clock.sleeperCount == 0 }
    }

    @Test func queuedRequestThatTimesOutNeverLoads() async throws {
        let service = makeService(maxConcurrentLoads: 1)
        let first = fileURL("first")
        let queued = fileURL("queued")
        let later = fileURL("later")

        provide(service, first)
        provide(service, queued)
        try await yield { loader.started.count == 1 && clock.sleeperCount == 2 }
        clock.advance(by: .seconds(20))
        try await yield { replies.count == 2 }
        provide(service, later)
        loader.finish(first)
        try await yield { loader.started.count == 2 }

        #expect(replies.results(for: queued).map(\.failure) == [.timedOut])
        #expect(loader.started == [first, later])
    }

    @Test func finishingARequestCancelsItsTimeout() async throws {
        let service = makeService()
        let url = fileURL("a")

        provide(service, url)
        try await yield { loader.started.count == 1 && clock.sleeperCount == 1 }
        loader.finish(url)
        try await yield { replies.count == 1 }

        #expect(clock.sleeperCount == 0)
        #expect(replies.results(for: url).map(\.isSuccess) == [true])
    }

    @Test func concurrentRequestsLoadAtMostTwoAtATimeInArrivalOrderAndEachRepliesOnce() async throws {
        let service = makeService(maxConcurrentLoads: 2)
        let urls = (0..<5).map { fileURL("model\($0)") }

        urls.forEach { provide(service, $0) }
        try await yield { loader.started.count == 2 }
        #expect(loader.started == Array(urls[0..<2]))
        loader.finish(urls[1])
        try await yield { loader.started.count == 3 }
        loader.finish(urls[0], with: .failure(.unreadable))
        try await yield { loader.started.count == 4 }
        loader.finish(urls[2])
        try await yield { loader.started.count == 5 }
        loader.finish(urls[4])
        loader.finish(urls[3])
        try await yield { replies.count == 5 }

        #expect(loader.started == urls)
        #expect(loader.maxInFlight == 2)
        #expect(urls.map { replies.results(for: $0).count } == [1, 1, 1, 1, 1])
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ThumbnailAwaitCompletionTests {
    @Test func returnsWhenCompleted() async throws {
        try await awaitCompletion { complete in complete() }
    }

    @Test func throwsWhatStartThrows() async {
        struct StartFailed: Error {}
        await #expect(throws: StartFailed.self) {
            try await awaitCompletion { _ in throw StartFailed() }
        }
    }

    @Test func cancellationResumesOnceAndALateCompletionIsIgnored() async throws {
        let complete = Mutex<(@Sendable () -> Void)?>(nil)
        let waiting = Task { @MainActor in
            try await awaitCompletion { done in complete.withLock { $0 = done } }
        }
        try await yield { complete.withLock { $0 } != nil }

        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        // A second resume of the checked continuation would trap here.
        complete.withLock { $0 }?()
    }

    @Test func alreadyCancelledTaskDoesNotWait() async {
        let waiting = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try await awaitCompletion { _ in }
        }
        await #expect(throws: CancellationError.self) { try await waiting.value }
    }
}

@Suite struct ThumbnailAspectFitTests {
    @Test(arguments: [
        (CGSize(width: 100, height: 100), CGSize(width: 256, height: 256), CGRect(x: 0, y: 0, width: 256, height: 256)),
        (CGSize(width: 200, height: 100), CGSize(width: 256, height: 256), CGRect(x: 0, y: 64, width: 256, height: 128)),
        (CGSize(width: 100, height: 200), CGSize(width: 256, height: 256), CGRect(x: 64, y: 0, width: 128, height: 256)),
        (CGSize(width: 512, height: 512), CGSize(width: 300, height: 200), CGRect(x: 50, y: 0, width: 200, height: 200)),
    ])
    func fitsTheImageCentredInTheContext(image: CGSize, bounds: CGSize, expected: CGRect) {
        #expect(ThumbnailService.aspectFitRect(for: image, in: bounds) == expected)
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { error } else { nil }
    }

    var isSuccess: Bool {
        if case .success = self { true } else { false }
    }
}
