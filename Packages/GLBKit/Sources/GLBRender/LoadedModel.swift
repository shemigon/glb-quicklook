import GLBFormat
import RealityKit

/// A converted model, ready to add to a scene. Main-actor bound, like every RealityKit entity.
@MainActor
public struct LoadedModel {
    public let entity: Entity
    public let summary: ModelSummary
    public let framing: Framing

    public init(entity: Entity, summary: ModelSummary, framing: Framing) {
        self.entity = entity
        self.summary = summary
        self.framing = framing
    }
}
