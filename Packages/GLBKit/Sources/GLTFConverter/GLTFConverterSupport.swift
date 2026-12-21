// GLBLook: not part of GLTFKit2. The error type, result type, limits and accessor bounds checks
// that the patched converter (GLTFRealityKit.swift, GLTFAnimationHelpers.swift) relies on.
import GLBFormat
import GLTFKit2
import os
import RealityKit

let converterLog = Log.logger("converter")

/// Every way the converter refuses a scene instead of trapping.
public enum GLTFConverterError: Error, Equatable, Sendable {
    case noMetalDevice
    /// An accessor whose bytes lie outside its buffer, or positions or indices that read as zeros
    /// (what an undecodable Draco primitive falls back to).
    case invalidAccessor(String)
    /// Attribute counts disagree, an index is out of range, or similar.
    case invalidPrimitive(String)
    case invalidAnimation(String)
    case cancelled
}

/// What the converter caps on its own, beyond what `ValidatedGLTF` checked.
public struct GLTFConversionLimits: Sendable, Equatable {
    /// Frames sampled for one animation clip.
    public var maxAnimationFrames: Int
    /// Frames × animated targets sampled for one clip.
    public var maxAnimationSamples: Int

    public init(maxAnimationFrames: Int, maxAnimationSamples: Int) {
        self.maxAnimationFrames = maxAnimationFrames
        self.maxAnimationSamples = maxAnimationSamples
    }

    /// 30 frames per second for ten minutes; about 100 MB of sampled transforms per clip.
    public static let standard = GLTFConversionLimits(maxAnimationFrames: 18_000,
                                                      maxAnimationSamples: 2_000_000)
}

/// A converted scene, the animation clips stored on it and those that could not be converted,
/// and the images whose textures could not be built.
public struct GLTFConversionResult {
    /// One of the asset's animations: its position in `GLTFAsset.animations` and its name there.
    public struct Animation: Equatable, Sendable {
        public let index: Int
        public let name: String?
    }

    public let entity: Entity
    /// In `entity.availableAnimations` order.
    public let storedAnimations: [Animation]
    public let skippedAnimations: [Animation]
    /// The name of each image a texture could not be built from, once per image; nil when unnamed.
    /// Images are renumbered by `ValidatedGLTF`, so a position here would not match the file's.
    public let failedImages: [String?]
}

func checkNotCancelled() throws {
    if Task.isCancelled { throw GLTFConverterError.cancelled }
}

extension GLTFAccessor {
    /// Component size and count as `GLTFPackedDataForAccessor` copies them (matrix column padding
    /// ignored, as there).
    var packedLayout: (componentSize: Int, componentCount: Int)? {
        let componentSize: Int
        switch componentType {
        case .byte, .unsignedByte: componentSize = 1
        case .short, .unsignedShort: componentSize = 2
        case .unsignedInt, .float: componentSize = 4
        default: return nil
        }
        switch dimension {
        case .scalar: return (componentSize, 1)
        case .vector2: return (componentSize, 2)
        case .vector3: return (componentSize, 3)
        case .vector4, .matrix2: return (componentSize, 4)
        case .matrix3: return (componentSize, 9)
        case .matrix4: return (componentSize, 16)
        default: return nil
        }
    }

    /// Neither a buffer view nor sparse data: the spec reads it as zeros, and so does
    /// `GLTFPackedDataForAccessor`. GLTFKit2 also leaves such accessors when a Draco primitive
    /// fails to decode.
    var readsAsZeros: Bool { bufferView == nil && sparse == nil }

    /// Throws unless every byte any reader of this accessor touches lies inside its buffer view and
    /// buffer, including the sparse indices and values, and every sparse index is below `count`.
    func checkReadable() throws {
        guard let layout = packedLayout, count >= 0, offset >= 0 else {
            throw GLTFConverterError.invalidAccessor("unsupported type or negative count/offset")
        }
        let componentSize = layout.componentSize
        let elementSize = componentSize * layout.componentCount
        if let bufferView {
            let stride = bufferView.stride == 0 ? elementSize : bufferView.stride
            guard bufferView.stride >= 0,
                  offset % componentSize == 0, stride % componentSize == 0 else {
                throw GLTFConverterError.invalidAccessor("misaligned or negative stride")
            }
            try bufferView.checkContains(offset: offset, elementCount: count, stride: stride,
                                         elementSize: elementSize, componentSize: componentSize)
        }
        if let sparse {
            try checkSparse(sparse, elementSize: elementSize, componentSize: componentSize)
        }
    }

    private func checkSparse(_ sparse: GLTFSparseStorage, elementSize: Int, componentSize: Int) throws {
        let indexSize: Int
        switch sparse.indexComponentType {
        case .unsignedByte: indexSize = 1
        case .unsignedShort: indexSize = 2
        case .unsignedInt: indexSize = 4
        default: throw GLTFConverterError.invalidAccessor("sparse index type")
        }
        guard sparse.count >= 0, sparse.count <= count, sparse.indexOffset >= 0, sparse.valueOffset >= 0,
              sparse.indexOffset % indexSize == 0 else {
            throw GLTFConverterError.invalidAccessor("sparse count/offset")
        }
        guard sparse.count > 0 else { return }
        let valueStride = sparse.values.stride == 0 ? elementSize : sparse.values.stride
        try sparse.indices.checkContains(offset: sparse.indexOffset, elementCount: sparse.count,
                                         stride: indexSize, elementSize: indexSize, componentSize: indexSize)
        try sparse.values.checkContains(offset: sparse.valueOffset, elementCount: sparse.count,
                                        stride: valueStride, elementSize: elementSize, componentSize: componentSize)
        // GLTFPackedDataForAccessor writes each sparse value at its index without checking it.
        guard let data = sparse.indices.buffer.data else {
            throw GLTFConverterError.invalidAccessor("sparse indices have no data")
        }
        let start = sparse.indices.offset + sparse.indexOffset
        let isInRange = data.withUnsafeBytes { raw -> Bool in
            for i in 0..<sparse.count {
                let position = start + i * indexSize
                let index: Int
                switch indexSize {
                case 1: index = Int(raw.load(fromByteOffset: position, as: UInt8.self))
                case 2: index = Int(raw.loadUnaligned(fromByteOffset: position, as: UInt16.self))
                default: index = Int(raw.loadUnaligned(fromByteOffset: position, as: UInt32.self))
                }
                if index >= count { return false }
            }
            return true
        }
        guard isInRange else { throw GLTFConverterError.invalidAccessor("sparse index out of range") }
    }
}

extension GLTFBufferView {
    /// Throws unless `elementCount` elements of `elementSize` bytes, `stride` apart and starting
    /// `offset` bytes into this view, lie inside both this view and its buffer's data.
    func checkContains(offset: Int, elementCount: Int, stride: Int, elementSize: Int,
                       componentSize: Int) throws {
        guard let data = buffer.data else { throw GLTFConverterError.invalidAccessor("buffer has no data") }
        guard self.offset >= 0, length >= 0, self.offset % componentSize == 0,
              case let (viewEnd, overflow) = self.offset.addingReportingOverflow(length), !overflow,
              viewEnd <= data.count else {
            throw GLTFConverterError.invalidAccessor("buffer view outside buffer")
        }
        guard elementCount > 0 else { return }
        let (lastStart, o1) = (elementCount - 1).multipliedReportingOverflow(by: stride)
        let (relativeStart, o2) = offset.addingReportingOverflow(lastStart)
        let (end, o3) = relativeStart.addingReportingOverflow(elementSize)
        guard !o1, !o2, !o3, end <= length else {
            throw GLTFConverterError.invalidAccessor("accessor outside buffer view")
        }
    }
}

extension GLTFPrimitive {
    /// Throws unless every attribute is readable and all have the same count, which is returned.
    /// Draco-decoded attributes come from our plugin and are not validated by `ValidatedGLTF`.
    func checkedVertexCount() throws -> Int {
        var vertexCount: Int?
        for attribute in attributes {
            try attribute.accessor.checkReadable()
            if let vertexCount, vertexCount != attribute.accessor.count {
                throw GLTFConverterError.invalidPrimitive("attribute counts differ")
            }
            vertexCount = attribute.accessor.count
        }
        return vertexCount ?? 0
    }
}

extension GLTFConversionLimits {
    /// The number of frames `stride(from: start, through: end, by: interval)` yields, refusing
    /// non-finite or negative times, a non-positive interval, and more than `maxAnimationFrames`.
    func checkedFrameCount(start: Float, end: Float, interval: Float) throws -> Int {
        guard start.isFinite, end.isFinite, start >= 0, end >= start, interval.isFinite, interval > 0 else {
            throw GLTFConverterError.invalidAnimation("time range")
        }
        let intervals = (Double(end) - Double(start)) / Double(interval)
        guard intervals + 1 <= Double(maxAnimationFrames) else {
            throw GLTFConverterError.invalidAnimation("too many frames")
        }
        return Int(intervals) + 1
    }

    /// Adds `frames × tracks` to the samples one clip has used, refusing to pass `maxAnimationSamples`.
    func charge(frames: Int, tracks: Int, to used: inout Int) throws {
        let (samples, o1) = frames.multipliedReportingOverflow(by: tracks)
        let (total, o2) = used.addingReportingOverflow(samples)
        guard !o1, !o2, total <= maxAnimationSamples else {
            throw GLTFConverterError.invalidAnimation("too many samples")
        }
        used = total
    }
}

/// Key times are finite, non-negative and non-decreasing; interpolation assumes all three.
func checkKeyTimes(_ times: [Float]) throws {
    guard let first = times.first, first.isFinite, first >= 0,
          zip(times, times.dropFirst()).allSatisfy({ $1.isFinite && $1 >= $0 }) else {
        throw GLTFConverterError.invalidAnimation("key times")
    }
}
