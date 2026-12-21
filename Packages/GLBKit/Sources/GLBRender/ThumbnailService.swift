import CoreGraphics
import Foundation
import GLBFormat

/// Serves Quick Look thumbnail requests: replies exactly once per request (success, failure or
/// timeout) and keeps at most `maxConcurrentLoads` models in memory at a time.
public final class ThumbnailService: Sendable {
    public typealias Reply = @Sendable (Result<CGImage, ThumbnailError>) -> Void

    public init(limits: Limits = .thumbnail, maxConcurrentLoads: Int = 2, timeout: Duration = .seconds(20)) {
        preconditionFailure("C0 stub: W3")
    }

    public func provide(fileURL: URL, maximumSize: CGSize, scale: CGFloat, reply: @escaping Reply) {
        preconditionFailure("C0 stub: W3")
    }
}
