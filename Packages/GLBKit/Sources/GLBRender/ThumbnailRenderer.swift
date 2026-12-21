import CoreGraphics
import Foundation
import GLBFormat

public enum ThumbnailError: Error, Equatable, Sendable {
    case load(ModelLoadError)
    case renderFailed(String)
    case timedOut
}

/// Renders a `LoadedModel` offscreen to an image.
public enum ThumbnailRenderer {
    @MainActor
    public static func render(
        _ model: LoadedModel, size: CGSize, scale: CGFloat
    ) async throws(ThumbnailError) -> CGImage {
        preconditionFailure("C0 stub: W3")
    }
}
