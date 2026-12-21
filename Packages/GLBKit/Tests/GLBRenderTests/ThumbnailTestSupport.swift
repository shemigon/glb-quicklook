import CoreGraphics
import Foundation
import GLBFormat
import Synchronization
import Testing
@testable import GLBRender

/// A clock that moves only when the test advances it.
final class ManualClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private struct Sleeper {
        let id: Int
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant(offset: .zero)
        var nextID = 0
        var sleepers: [Sleeper] = []
    }

    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }
    var sleeperCount: Int { state.withLock { $0.sleepers.count } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            return state.nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                enum Outcome { case wait, wake, cancel }
                // Checked under the lock the cancel handler also takes, after `cancel()` set the flag.
                let outcome: Outcome = state.withLock { state in
                    if Task.isCancelled { return .cancel }
                    if deadline <= state.now { return .wake }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return .wait
                }
                switch outcome {
                case .wait: break
                case .wake: continuation.resume()
                case .cancel: continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let sleeper = state.withLock { state in
                state.sleepers.firstIndex { $0.id == id }.map { state.sleepers.remove(at: $0) }
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let now = state.now
            let due = state.sleepers.filter { $0.deadline <= now }
            state.sleepers.removeAll { $0.deadline <= now }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }
}

/// A loader whose loads park until the test finishes them; counts how many run at once.
/// Like a slow parse, it ignores cancellation.
@MainActor
final class ControlledLoader {
    private(set) var started: [URL] = []
    private(set) var limits: [Limits] = []
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0
    private var pending: [URL: CheckedContinuation<Result<String, ModelLoadError>, Never>] = [:]

    func load(_ url: URL, _ limits: Limits) async throws(ModelLoadError) -> String {
        started.append(url)
        self.limits.append(limits)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        let result = await withCheckedContinuation { pending[url] = $0 }
        inFlight -= 1
        return try result.get()
    }

    func finish(_ url: URL, with result: Result<String, ModelLoadError> = .success("model")) {
        guard let continuation = pending.removeValue(forKey: url) else {
            Issue.record("no load in flight for \(url.lastPathComponent)")
            return
        }
        continuation.resume(returning: result)
    }
}

/// Every reply the service sent, per file, in order.
final class ReplyLog: Sendable {
    private let replies = Mutex<[(URL, Result<CGImage, ThumbnailError>)]>([])

    func reply(for url: URL) -> ThumbnailService.Reply {
        { result in self.replies.withLock { $0.append((url, result)) } }
    }

    var count: Int { replies.withLock { $0.count } }

    func results(for url: URL) -> [Result<CGImage, ThumbnailError>] {
        replies.withLock { $0.filter { $0.0 == url }.map(\.1) }
    }
}

/// Lets other tasks run until `condition` holds. A condition that never comes true ends when the
/// suite's `.timeLimit` cancels the test.
@MainActor
func yield(until condition: @MainActor () -> Bool) async throws {
    while !condition() {
        try Task.checkCancellation()
        await Task.yield()
    }
}

func fileURL(_ name: String) -> URL {
    URL(filePath: "/models/\(name).glb")
}

func makeImage(width: Int = 1, height: Int = 1) -> CGImage {
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let image = context.makeImage() else {
        preconditionFailure("could not make a test image")
    }
    return image
}
