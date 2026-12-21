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
    /// Bytes the Draco plugin may allocate for decoded attributes and indices across one parse;
    /// the validator also refuses a single primitive declaring more.
    public var maxDecodedDracoBytes: Int
    public var maxAccessorElements: Int
    public var maxTriangles: Int
    /// Vertices the converter builds: each primitive's vertex count times one plus its morph
    /// targets, for every node drawing its mesh. Sized to unindexed triangles at `maxTriangles`, so
    /// it binds only on vertices the triangles don't account for: an accessor shared by many
    /// primitives, morph targets, accessors with no data.
    public var maxVertices: Int
    public var maxNodes: Int
    public var maxNodeDepth: Int
    public var maxMeshes: Int
    public var maxMaterials: Int
    public var maxAnimations: Int
    /// Nesting of JSON objects and arrays, checked before the JSON parser runs.
    public var maxJSONDepth: Int
    /// Values in the JSON (`{`, `[` and `,` outside strings), counted in the same scan as the depth:
    /// the JSON is materialized three times, and most of its arrays have no count cap of their own.
    public var maxJSONTokens: Int
    /// Keyframes the converter may sample across all animations, estimated the way it resamples
    /// (at least 30 per second per animated node). An animation past the budget is skipped.
    public var maxAnimationSamples: Int

    public init(
        maxFileBytes: Int, maxTotalBufferBytes: Int, maxImagePixels: Int, maxTotalImagePixels: Int,
        maxDecodedDracoBytes: Int, maxAccessorElements: Int, maxTriangles: Int, maxVertices: Int,
        maxNodes: Int, maxNodeDepth: Int, maxMeshes: Int, maxMaterials: Int, maxAnimations: Int,
        maxJSONDepth: Int = 64, maxJSONTokens: Int, maxAnimationSamples: Int = 4_000_000
    ) {
        self.maxFileBytes = maxFileBytes
        self.maxTotalBufferBytes = maxTotalBufferBytes
        self.maxImagePixels = maxImagePixels
        self.maxTotalImagePixels = maxTotalImagePixels
        self.maxDecodedDracoBytes = maxDecodedDracoBytes
        self.maxAccessorElements = maxAccessorElements
        self.maxTriangles = maxTriangles
        self.maxVertices = maxVertices
        self.maxNodes = maxNodes
        self.maxNodeDepth = maxNodeDepth
        self.maxMeshes = maxMeshes
        self.maxMaterials = maxMaterials
        self.maxAnimations = maxAnimations
        self.maxJSONDepth = maxJSONDepth
        self.maxJSONTokens = maxJSONTokens
        self.maxAnimationSamples = maxAnimationSamples
    }

    private static let mebibyte = 1 << 20

    public static let preview = Limits(
        maxFileBytes: 512 * mebibyte, maxTotalBufferBytes: 512 * mebibyte,
        maxImagePixels: 8192 * 8192, maxTotalImagePixels: 256 * mebibyte,
        maxDecodedDracoBytes: 512 * mebibyte, maxAccessorElements: 32_000_000,
        maxTriangles: 20_000_000, maxVertices: 60_000_000, maxNodes: 100_000, maxNodeDepth: 256,
        maxMeshes: 50_000, maxMaterials: 10_000, maxAnimations: 1_000, maxJSONTokens: 8_000_000
    )

    public static let thumbnail = Limits(
        maxFileBytes: 64 * mebibyte, maxTotalBufferBytes: 64 * mebibyte,
        maxImagePixels: 4096 * 4096, maxTotalImagePixels: 64 * mebibyte,
        maxDecodedDracoBytes: 128 * mebibyte, maxAccessorElements: 8_000_000,
        maxTriangles: 5_000_000, maxVertices: 15_000_000, maxNodes: 20_000, maxNodeDepth: 128,
        maxMeshes: 10_000, maxMaterials: 2_000, maxAnimations: 1_000, maxJSONTokens: 2_000_000,
        maxAnimationSamples: 1_000_000
    )
}
