/// What the info panel and the presentation logic know about a model.
public struct ModelSummary: Sendable, Equatable {
    /// Something drawn differently from the file's intent; any note makes the render "approximate".
    public enum RenderNote: Sendable, Equatable, Hashable {
        case extensionApproximated(String)
        case resourceMissing(String)
        case animationSkipped(String)
    }

    public var fileName: String
    public var generator: String?
    public var meshCount: Int
    public var primitiveCount: Int
    public var triangleCount: Int
    public var vertexCount: Int
    public var materialCount: Int
    public var textureCount: Int
    public var nodeCount: Int
    /// In file order; the index is the clip id.
    public var animationNames: [String]
    public var renderNotes: [RenderNote]

    public init(
        fileName: String, generator: String? = nil, meshCount: Int = 0, primitiveCount: Int = 0,
        triangleCount: Int = 0, vertexCount: Int = 0, materialCount: Int = 0, textureCount: Int = 0,
        nodeCount: Int = 0, animationNames: [String] = [], renderNotes: [RenderNote] = []
    ) {
        self.fileName = fileName
        self.generator = generator
        self.meshCount = meshCount
        self.primitiveCount = primitiveCount
        self.triangleCount = triangleCount
        self.vertexCount = vertexCount
        self.materialCount = materialCount
        self.textureCount = textureCount
        self.nodeCount = nodeCount
        self.animationNames = animationNames
        self.renderNotes = renderNotes
    }

    /// The name a clip shows: its own, or "Animation n" (from 1) when it has none.
    public static func animationDisplayName(_ name: String?, index: Int) -> String {
        if let name, !name.isEmpty { return name }
        return "Animation \(index + 1)"
    }

    public var hasGeometry: Bool { vertexCount > 0 }
    public var isApproximate: Bool { !renderNotes.isEmpty }
}
