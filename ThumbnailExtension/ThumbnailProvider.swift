import GLBRender
import QuickLookThumbnailing

final class ThumbnailProvider: QLThumbnailProvider {
    /// One per extension process, so its load limit spans every request Finder sends. QuickLook
    /// instantiates the provider itself, so there is no composition root to inject it from.
    private static let service = ThumbnailService()

    override func provideThumbnail(
        for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        Self.service.provideThumbnail(for: request, handler)
    }
}
