/// Every cap on untrusted input, in one place. `.preview` serves the preview extension and the
/// host app; `.thumbnail` serves the thumbnail extension, which runs without a user action on
/// every file Finder shows, so its caps are lower.
public struct Limits: Sendable, Equatable {
    public var maxFileBytes: Int
    /// Sum of all buffer bytes after resolving external files and data: URIs.
    public var maxTotalBufferBytes: Int
    /// Width × height of any single image, read from its header before anything decodes it.
    public var maxImagePixels: Int
    public var maxTotalImagePixels: Int
    /// Bytes the Draco plugin may allocate for one decoded primitive.
    public var maxDecodedDracoBytes: Int
    public var maxAccessorElements: Int
    public var maxTriangles: Int
    public var maxNodes: Int
    public var maxNodeDepth: Int
    public var maxMeshes: Int
    public var maxMaterials: Int
    public var maxAnimations: Int

    public init(
        maxFileBytes: Int, maxTotalBufferBytes: Int, maxImagePixels: Int, maxTotalImagePixels: Int,
        maxDecodedDracoBytes: Int, maxAccessorElements: Int, maxTriangles: Int, maxNodes: Int,
        maxNodeDepth: Int, maxMeshes: Int, maxMaterials: Int, maxAnimations: Int
    ) {
        self.maxFileBytes = maxFileBytes
        self.maxTotalBufferBytes = maxTotalBufferBytes
        self.maxImagePixels = maxImagePixels
        self.maxTotalImagePixels = maxTotalImagePixels
        self.maxDecodedDracoBytes = maxDecodedDracoBytes
        self.maxAccessorElements = maxAccessorElements
        self.maxTriangles = maxTriangles
        self.maxNodes = maxNodes
        self.maxNodeDepth = maxNodeDepth
        self.maxMeshes = maxMeshes
        self.maxMaterials = maxMaterials
        self.maxAnimations = maxAnimations
    }

    private static let mebibyte = 1 << 20

    public static let preview = Limits(
        maxFileBytes: 512 * mebibyte, maxTotalBufferBytes: 512 * mebibyte,
        maxImagePixels: 8192 * 8192, maxTotalImagePixels: 256 * mebibyte,
        maxDecodedDracoBytes: 512 * mebibyte, maxAccessorElements: 32_000_000,
        maxTriangles: 20_000_000, maxNodes: 100_000, maxNodeDepth: 256,
        maxMeshes: 50_000, maxMaterials: 10_000, maxAnimations: 1_000
    )

    public static let thumbnail = Limits(
        maxFileBytes: 64 * mebibyte, maxTotalBufferBytes: 64 * mebibyte,
        maxImagePixels: 4096 * 4096, maxTotalImagePixels: 64 * mebibyte,
        maxDecodedDracoBytes: 128 * mebibyte, maxAccessorElements: 8_000_000,
        maxTriangles: 5_000_000, maxNodes: 20_000, maxNodeDepth: 128,
        maxMeshes: 10_000, maxMaterials: 2_000, maxAnimations: 1_000
    )
}
