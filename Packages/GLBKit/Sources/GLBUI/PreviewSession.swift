import Foundation

/// Runs a `PreviewModel`'s loads for a host that outlives one file: the Quick Look controller
/// (which Quick Look may reuse across files) and a host-app window. Each `load` cancels the one
/// before it; `cancel` stops a load in progress when the preview goes away, and `resume` restarts
/// it if the preview comes back.
@MainActor
public final class PreviewSession {
    public let model: PreviewModel

    private struct Request {
        let url: URL
        let folderAccess: URL?
    }

    private enum State {
        case empty
        case running(Request, Task<Void, Never>, id: Int)
        case finished
        /// `cancel` stopped this request before it finished.
        case interrupted(Request)
    }

    private var state = State.empty
    private var nextID = 0

    public init(model: PreviewModel) {
        self.model = model
    }

    public func load(_ url: URL, folderAccess: URL? = nil) {
        start(Request(url: url, folderAccess: folderAccess))
    }

    public func cancel() {
        guard case .running(let request, let task, _) = state else { return }
        task.cancel()
        state = .interrupted(request)
    }

    public func resume() {
        guard case .interrupted(let request) = state else { return }
        start(request)
    }

    /// The load in progress, if any.
    var currentLoad: Task<Void, Never>? {
        if case .running(_, let task, _) = state { task } else { nil }
    }

    private func start(_ request: Request) {
        if case .running(_, let task, _) = state {
            task.cancel()
        }
        nextID += 1
        let id = nextID
        let model = model
        let task = Task { [weak self] in
            await model.load(request.url, folderAccess: request.folderAccess)
            self?.finish(id)
        }
        state = .running(request, task, id: id)
    }

    private func finish(_ id: Int) {
        guard case .running(_, _, let current) = state, current == id else { return }
        state = .finished
    }
}
