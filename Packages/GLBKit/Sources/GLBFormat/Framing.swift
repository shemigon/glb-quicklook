/// Where to put a camera so a model's bounds fill the view.
public struct Framing: Sendable, Equatable {
    public let target: SIMD3<Float>
    public let distance: Float
    public let near: Float
    public let far: Float

    public init(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>, verticalFieldOfViewDegrees: Float) {
        preconditionFailure("C0 stub: W1")
    }

    /// Camera position on the default three-quarter view direction.
    public var eye: SIMD3<Float> {
        preconditionFailure("C0 stub: W1")
    }
}
