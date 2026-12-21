import AppKit
import CoreGraphics
import Foundation
import GLBFormat
import QuickLookThumbnailing
import Synchronization

/// Serves Quick Look thumbnail requests: replies exactly once per request (success, failure or
/// timeout) and keeps at most `maxConcurrentLoads` models in memory at a time.
///
/// Requests start in arrival order. The timeout counts from arrival, so a request still queued
/// when it fires is replied `.timedOut` and never loads. A job that times out is cancelled: it is
/// never rendered, a render in progress stops waiting for the GPU, and the loader checks between
/// steps. It keeps its slot until it actually returns, so memory stays bounded, and its late result
/// is dropped; a fault is logged if it is still running at twice the timeout.
public final class ThumbnailService: Sendable {
    public typealias Reply = @Sendable (Result<CGImage, ThumbnailError>) -> Void

    private let maxConcurrentLoads: Int
    private let timeout: Duration
    /// Load then render, on the main actor; built once in `init` from the two steps.
    private let pipeline: @MainActor @Sendable (Job) async -> Result<CGImage, ThumbnailError>
    private let clock: any Clock<Duration>
    private let state = Mutex(State())
    private let log = Log.logger("Thumbnail")

    public convenience init(limits: Limits = .thumbnail, maxConcurrentLoads: Int = 2, timeout: Duration = .seconds(20)) {
        self.init(
            limits: limits, maxConcurrentLoads: maxConcurrentLoads, timeout: timeout,
            // The extension reads only the file Finder hands it, so no folder access.
            load: { url, limits throws(ModelLoadError) in
                try await ModelLoader.load(url, folderAccess: nil, limits: limits)
            },
            render: { model, size, scale throws(ThumbnailError) in
                try await ThumbnailRenderer.render(model, size: size, scale: scale)
            },
            clock: ContinuousClock()
        )
    }

    /// `Model` is `LoadedModel` in production; tests substitute their own.
    init<Model>(
        limits: Limits, maxConcurrentLoads: Int, timeout: Duration,
        load: @escaping @MainActor @Sendable (URL, Limits) async throws(ModelLoadError) -> Model,
        render: @escaping @MainActor @Sendable (Model, CGSize, CGFloat) async throws(ThumbnailError) -> CGImage,
        clock: any Clock<Duration>
    ) {
        precondition(maxConcurrentLoads > 0, "ThumbnailService needs at least one load slot")
        self.maxConcurrentLoads = maxConcurrentLoads
        self.timeout = timeout
        self.clock = clock
        self.pipeline = { job in
            let model: Model
            do throws(ModelLoadError) {
                model = try await load(job.fileURL, limits)
            } catch {
                return .failure(.load(error))
            }
            // A job that timed out while loading is abandoned: never render it.
            if Task.isCancelled {
                return .failure(.load(.cancelled))
            }
            do throws(ThumbnailError) {
                return .success(try await render(model, job.size, job.scale))
            } catch {
                return .failure(error)
            }
        }
    }

    /// Renders a square thumbnail on the shorter side of `maximumSize` and calls `reply` exactly
    /// once. Callable from any thread.
    public func provide(fileURL: URL, maximumSize: CGSize, scale: CGFloat, reply: @escaping Reply) {
        let side = min(maximumSize.width, maximumSize.height)
        let job = Job(fileURL: fileURL, size: CGSize(width: side, height: side), scale: scale)
        state.withLock { state in
            let id = state.nextID
            state.nextID += 1
            state.requests.append(Request(id: id, job: job, reply: reply, phase: .queued(timer: startTimer(id))))
            startReady(&state)
        }
    }

    // MARK: - Transitions (state changes under the lock; replies and cancels run after unlocking)

    private func timedOut(_ id: UInt64) {
        let expired: (job: Job, stage: String, effects: [Effect])? = state.withLock { state in
            guard let index = state.requests.firstIndex(where: { $0.id == id }) else { return nil }
            let request = state.requests[index]
            switch request.phase {
            case .queued:
                state.requests.remove(at: index)
                return (request.job, "queued", [{ request.reply(.failure(.timedOut)) }])
            case .loading(let work, _):
                state.requests[index].phase = .abandoned(watchdog: startWatchdog(request.job))
                return (request.job, "loading or rendering", [{ request.reply(.failure(.timedOut)) }, { work.cancel() }])
            case .abandoned:
                return nil
            }
        }
        guard let expired else { return }
        log.notice("Thumbnail of \(expired.job.fileName, privacy: .private) timed out after \(self.timeout, privacy: .public) while \(expired.stage, privacy: .public)")
        expired.effects.forEach { $0() }
    }

    private func finished(_ id: UInt64, _ result: Result<CGImage, ThumbnailError>) {
        let done: (job: Job, delivered: Bool, effects: [Effect])? = state.withLock { state in
            guard let index = state.requests.firstIndex(where: { $0.id == id }) else { return nil }
            let request = state.requests.remove(at: index)
            startReady(&state)
            switch request.phase {
            case .loading(_, let timer):
                return (request.job, true, [{ request.reply(result) }, { timer.cancel() }])
            case .abandoned(let watchdog):
                return (request.job, false, [{ watchdog.cancel() }])
            case .queued:
                preconditionFailure("a queued thumbnail request finished without starting")
            }
        }
        guard let done else { return }
        if !done.delivered {
            // Already replied `.timedOut`; the result is usually the cancellation error.
            let outcome = switch result {
            case .success: "an image"
            case .failure(let error): String(describing: error)
            }
            log.debug("Dropped the late thumbnail result for \(done.job.fileName, privacy: .private): \(outcome, privacy: .public)")
        } else if case .failure(let error) = result {
            log.error("Thumbnail of \(done.job.fileName, privacy: .private) failed: \(String(describing: error), privacy: .public)")
        }
        done.effects.forEach { $0() }
    }

    /// Starts queued requests, oldest first, while a load slot is free.
    private func startReady(_ state: inout State) {
        var busy = state.requests.count(where: \.phase.holdsLoadSlot)
        while busy < maxConcurrentLoads,
              let index = state.requests.firstIndex(where: \.phase.isQueued),
              case .queued(let timer) = state.requests[index].phase {
            state.requests[index].phase = .loading(work: startWork(state.requests[index]), timer: timer)
            busy += 1
        }
    }

    // MARK: - Tasks

    private func startTimer(_ id: UInt64) -> Task<Void, Never> {
        Task { [clock, timeout] in
            do {
                try await clock.sleep(for: timeout)
            } catch {
                return  // Cancelled: the request finished first.
            }
            self.timedOut(id)
        }
    }

    /// Fires one more `timeout` after a job was abandoned. A load or render that ignores
    /// cancellation that long may never give its slot back.
    private func startWatchdog(_ job: Job) -> Task<Void, Never> {
        Task { [clock, timeout, log, fileName = job.fileName] in
            do {
                try await clock.sleep(for: timeout)
            } catch {
                return  // Cancelled: the abandoned job returned.
            }
            log.fault("Thumbnail job for \(fileName, privacy: .private) still running \(timeout * 2, privacy: .public) after its request arrived; it keeps its load slot")
        }
    }

    private func startWork(_ request: Request) -> Task<Void, Never> {
        Task { @MainActor [job = request.job, id = request.id] in
            let result = await self.pipeline(job)
            self.finished(id, result)
        }
    }
}

// MARK: - State

extension ThumbnailService {
    private typealias Effect = @Sendable () -> Void

    private struct Job: Sendable {
        let fileURL: URL
        let size: CGSize
        let scale: CGFloat

        var fileName: String { fileURL.lastPathComponent }
    }

    private struct Request {
        let id: UInt64
        let job: Job
        let reply: Reply
        var phase: Phase
    }

    private enum Phase {
        /// Waiting for a load slot; the timer replies `.timedOut` if it fires first.
        case queued(timer: Task<Void, Never>)
        /// Holding a slot; not yet replied.
        case loading(work: Task<Void, Never>, timer: Task<Void, Never>)
        /// Replied `.timedOut` but its load is still running: holds its slot, result dropped. The
        /// watchdog logs a fault if it is still running at twice the timeout.
        case abandoned(watchdog: Task<Void, Never>)

        var isQueued: Bool {
            if case .queued = self { true } else { false }
        }

        var holdsLoadSlot: Bool { !isQueued }
    }

    private struct State {
        var nextID: UInt64 = 0
        /// In arrival order; a request leaves when it is replied, or when an abandoned load returns.
        var requests: [Request] = []
    }
}

// MARK: - Quick Look

extension ThumbnailService {
    /// Answers a Quick Look thumbnail request: the rendered image drawn aspect-fit into
    /// `request.maximumSize`, or the error (Finder then shows the generic icon). `handler` is
    /// called exactly once.
    public func provideThumbnail(
        for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void
    ) {
        let contextSize = request.maximumSize
        // QuickLook accepts the handler on any thread, and `provide` calls it exactly once.
        nonisolated(unsafe) let handler = handler
        provide(fileURL: request.fileURL, maximumSize: contextSize, scale: request.scale) { result in
            switch result {
            case .success(let image):
                let rect = Self.aspectFitRect(
                    for: CGSize(width: image.width, height: image.height), in: contextSize
                )
                handler(QLThumbnailReply(contextSize: contextSize, currentContextDrawing: {
                    NSImage(cgImage: image, size: rect.size).draw(
                        in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                        respectFlipped: true, hints: nil
                    )
                    return true
                }), nil)
            case .failure(let error):
                handler(nil, error)
            }
        }
    }

    /// The largest rect with `imageSize`'s aspect ratio that fits `bounds`, centred.
    static func aspectFitRect(for imageSize: CGSize, in bounds: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
            width: size.width, height: size.height
        )
    }
}
