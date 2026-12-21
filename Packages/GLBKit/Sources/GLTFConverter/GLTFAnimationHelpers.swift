// Vendored from GLTFKit2 0.5.16 (https://github.com/warrenm/GLTFKit2), MIT License,
// Copyright (c) 2021 Warren Moore. Full licence text in THIRD-PARTY-NOTICES.md.
// Local modifications are marked "GLBLook:".
import GLTFKit2
import simd

func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float {
    return a + t * (b - a)
}

func lerp(_ a: simd_float3, _ b: simd_float3, _ t: Float) -> simd_float3 {
    return a + t * (b - a)
}

func lerp(_ a: simd_quatf, _ b: simd_quatf, _ t: Float) -> simd_quatf {
    return simd_quatf(vector: a.vector + t * (b.vector - a.vector))
}

func unlerp(_ a: Float, _ b: Float, _ t: Float) -> Float {
    if a == b { return 0 } // No solution; avoid division by zero
    return (t - a) / (b - a)
}

private func cubicInterpolation<T: SIMD>(_ values: [T], key: Int, t: Float, duration: Float) -> T where T.Scalar == Float {
    let c = GLTFCubicSplineCoefficients(t, duration)
    let i = key * 3 + 1
    let left = values[i] * c.x + values[i + 1] * c.y
    let right = values[i + 2] * c.z + values[i + 3] * c.w
    return left + right
}

protocol GLTFAnimatedValue {
    var sampleCount: Int { get }
    var minimumTime: Float { get }
    var maximumTime: Float { get }
    var interpolation: GLTFInterpolationMode { get }
    var keyTimes: [Float] { get }
}

extension GLTFAnimatedValue {
    var sampleCount: Int {
        return keyTimes.count
    }

    var minimumTime: Float {
        return keyTimes.first ?? 0.0
    }

    var maximumTime: Float {
        return keyTimes.last ?? 0.0
    }

    func keyTimeIndicesForTime(_ time: Float) -> (index: Int, nextIndex: Int)? {
        guard !keyTimes.isEmpty else { return nil }
        if time <= keyTimes[0] {
            return (0, 0)
        }
        if time >= keyTimes[keyTimes.count - 1] {
            let lastIndex = keyTimes.count - 1
            return (lastIndex, lastIndex)
        }
        // Binary search
        var low = 0
        var high = keyTimes.count - 1
        while low < high - 1 {
            let mid = (low + high) / 2
            if keyTimes[mid] <= time {
                low = mid
            } else {
                high = mid
            }
        }
        return (low, high)
    }
}

class GLTFAnimatedVector3 : GLTFAnimatedValue {
    let keyTimes: [Float]
    let values: [SIMD3<Float>]
    let interpolation: GLTFInterpolationMode

    // GLBLook: throws instead of trapping, and a cubic sampler needs exactly three values per key
    // (the upstream precondition let one value per key through, which `value(at:)` overruns).
    init(keyTimes: [Float], values: [SIMD3<Float>], interpolation: GLTFInterpolationMode) throws {
        try checkValueCount(values.count, keyTimes: keyTimes, interpolation: interpolation)

        self.keyTimes = keyTimes
        self.values = values
        self.interpolation = interpolation
    }

    func value(at time: Float) -> SIMD3<Float> {
        guard !values.isEmpty else { return [0, 0, 0] }

        guard let (index, nextIndex) = keyTimeIndicesForTime(time) else {
            return values[0]
        }

        if index == nextIndex {
            return values[interpolation == .cubic ? index * 3 + 1 : index]
        }

        let t0 = keyTimes[index]
        let t1 = keyTimes[nextIndex]
        let factor = unlerp(t0, t1, time)

        switch interpolation {
        case .step:
            return values[index]
        case .linear:
            return lerp(values[index], values[nextIndex], factor)
        case .cubic:
            return cubicInterpolation(values, key: index, t: factor, duration: t1 - t0)
        default:
            return lerp(values[index], values[nextIndex], factor)
        }
    }
}

class GLTFAnimatedQuaternion : GLTFAnimatedValue {
    let keyTimes: [Float]
    let values: [SIMD4<Float>]
    let interpolation: GLTFInterpolationMode

    init(keyTimes: [Float], values: [simd_quatf], interpolation: GLTFInterpolationMode) throws {
        try checkValueCount(values.count, keyTimes: keyTimes, interpolation: interpolation) // GLBLook
        self.keyTimes = keyTimes
        self.values = values.map { $0.vector }
        self.interpolation = interpolation
    }

    func value(at time: Float) -> simd_quatf {
        guard !values.isEmpty else { return simd_quatf() }

        guard let (index, nextIndex) = keyTimeIndicesForTime(time) else {
            return simd_quatf(vector: values[0])
        }

        if index == nextIndex {
            return simd_quatf(vector: values[interpolation == .cubic ? index * 3 + 1 : index])
        }

        let t0 = keyTimes[index]
        let t1 = keyTimes[nextIndex]
        let factor = unlerp(t0, t1, time)

        switch interpolation {
        case .step:
            return simd_quatf(vector: values[index])
        case .cubic:
            let vector = cubicInterpolation(values, key: index, t: factor, duration: t1 - t0)
            return simd_quatf(vector: simd_normalize(vector))
        default:
            return simd_slerp(simd_quatf(vector: values[index]), simd_quatf(vector: values[nextIndex]), factor)
        }
    }
}

class GLTFTransformSampler {
    let startTime: Float
    let endTime: Float
    let recommendedSampleInterval: Float
    let translation: GLTFAnimatedVector3
    let rotation: GLTFAnimatedQuaternion
    let scale: GLTFAnimatedVector3
    let hasStepChannel: Bool

    // GLBLook: throws on unreadable or malformed samplers; the caller skips and reports the clip.
    init(target: GLTFNode, translationChannel: GLTFAnimationChannel?,
         rotationChannel: GLTFAnimationChannel?, scaleChannel: GLTFAnimationChannel?,
         maximumSampleInterval: Float) throws
    {
        var minTime: Float = .infinity, maxTime: Float = -.infinity
        for channel in [translationChannel, rotationChannel, scaleChannel] {
            if let sampler = channel?.sampler {
                let input = sampler.input
                let channelMinTime = input.minValues.first?.floatValue ?? .infinity
                let channelMaxTime = input.maxValues.first?.floatValue ?? -.infinity
                minTime = min(minTime, channelMinTime)
                maxTime = max(maxTime, channelMaxTime)
            }
        }
        var translationTimes = [minTime]; var translationValues = [target.translation]
        var translationInterp = GLTFInterpolationMode.linear
        if let sampler = translationChannel?.sampler,
           let times = try packedFloatArray(for: sampler.input),
           let values = try packedFloat3Array(for: sampler.output)
        {
            try checkKeyTimes(times) // GLBLook
            translationTimes = times
            translationValues = values
            translationInterp = sampler.interpolationMode

        }
        var rotationTimes = [minTime]; var rotationValues = [target.rotation]
        var rotationInterp = GLTFInterpolationMode.linear
        if let sampler = rotationChannel?.sampler,
           let times = try packedFloatArray(for: sampler.input),
           let values = try packedQuatfArray(for: sampler.output)
        {
            try checkKeyTimes(times) // GLBLook
            rotationTimes = times
            rotationValues = values
            rotationInterp = sampler.interpolationMode
        }
        var scaleTimes = [minTime]; var scaleValues = [target.scale]
        var scaleInterp = GLTFInterpolationMode.linear
        if let sampler = scaleChannel?.sampler,
           let times = try packedFloatArray(for: sampler.input),
           let values = try packedFloat3Array(for: sampler.output)
        {
            try checkKeyTimes(times) // GLBLook
            scaleTimes = times
            scaleValues = values
            scaleInterp = sampler.interpolationMode
        }
        startTime = minTime
        endTime = maxTime
        hasStepChannel = (translationInterp == .step) || (rotationInterp == .step) || (scaleInterp == .step)

        translation = try GLTFAnimatedVector3(keyTimes: translationTimes, values: translationValues, interpolation: translationInterp)
        rotation = try GLTFAnimatedQuaternion(keyTimes: rotationTimes, values: rotationValues, interpolation: rotationInterp)
        scale = try GLTFAnimatedVector3(keyTimes: scaleTimes, values: scaleValues, interpolation: scaleInterp)

        let duration = maxTime - minTime
        let averageKeyDuration = duration / Float(max(translationTimes.count, max(rotationTimes.count, scaleTimes.count)))
        recommendedSampleInterval = duration > 0 ? min(averageKeyDuration, maximumSampleInterval) : maximumSampleInterval
    }
}

// GLBLook: one value per key, three (in-tangent, value, out-tangent) for cubic, at least one key.
private func checkValueCount(_ count: Int, keyTimes: [Float], interpolation: GLTFInterpolationMode) throws {
    let expected = interpolation == .cubic ? keyTimes.count * 3 : keyTimes.count
    guard !keyTimes.isEmpty, count == expected else {
        throw GLTFConverterError.invalidAnimation("sampler value count")
    }
}

// GLBLook: declared `static inline` in GLTFKit2's source header but absent from the 0.5.16
// binary's header. Hermite coefficients in glTF order: value, out-tangent, in-tangent, value.
func GLTFCubicSplineCoefficients(_ t: Float, _ duration: Float) -> simd_float4 {
    let t2 = t * t, t3 = t2 * t
    return simd_make_float4(2 * t3 - 3 * t2 + 1, duration * (t3 - 2 * t2 + t),
                            duration * (t3 - t2), 3 * t2 - 2 * t3)
}
