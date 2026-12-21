import simd

/// Where to put a camera so a model's bounds fill the view.
public struct Framing: Sendable, Equatable {
    public let target: SIMD3<Float>
    public let distance: Float
    public let near: Float
    public let far: Float

    /// The vertical field of view of every GLBLook camera: thumbnails and the interactive preview.
    public static let verticalFieldOfViewDegrees: Float = 40

    /// Radius used when the bounds are a point, empty or not finite.
    private static let fallbackRadius: Float = 0.5
    private static let viewDirection = simd_normalize(SIMD3<Float>(0.6, 0.45, 1))

    public init(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>, verticalFieldOfViewDegrees: Float = Framing.verticalFieldOfViewDegrees) {
        let finite = all(boundsMin .== boundsMin) && all(boundsMax .== boundsMax)
            && simd_reduce_max(simd_abs(boundsMin)).isFinite && simd_reduce_max(simd_abs(boundsMax)).isFinite
            && all(boundsMin .<= boundsMax)
        let center = finite ? (boundsMin + boundsMax) / 2 : .zero
        let halfDiagonal = finite ? simd_length((boundsMax - boundsMin) / 2) : 0
        let radius = halfDiagonal.isNormal ? halfDiagonal : Self.fallbackRadius

        let degrees = verticalFieldOfViewDegrees.isFinite
            ? min(max(verticalFieldOfViewDegrees, 1), 179) : 60
        let halfAngle = degrees * .pi / 360
        // The bounding sphere touches the top and bottom of the view.
        let distance = radius / sin(halfAngle)

        target = center
        self.distance = distance
        near = radius / 100
        far = (distance + radius) * 10
    }

    /// Camera position on the default three-quarter view direction.
    public var eye: SIMD3<Float> {
        target + Self.viewDirection * distance
    }
}
