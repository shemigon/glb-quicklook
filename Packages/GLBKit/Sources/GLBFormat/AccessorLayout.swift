import Foundation

enum ComponentType: Int {
    case int8 = 5120, uint8 = 5121, int16 = 5122, uint16 = 5123, uint32 = 5125, float32 = 5126

    var size: Int {
        switch self {
        case .int8, .uint8: 1
        case .int16, .uint16: 2
        case .uint32, .float32: 4
        }
    }

    var isUnsignedInteger: Bool { self == .uint8 || self == .uint16 || self == .uint32 }
}

enum ElementType: String {
    case scalar = "SCALAR", vec2 = "VEC2", vec3 = "VEC3", vec4 = "VEC4"
    case mat2 = "MAT2", mat3 = "MAT3", mat4 = "MAT4"

    var componentCount: Int {
        switch self {
        case .scalar: 1
        case .vec2: 2
        case .vec3: 3
        case .vec4, .mat2: 4
        case .mat3: 9
        case .mat4: 16
        }
    }

    /// Bytes per element, with matrix columns padded to 4-byte boundaries (glTF 2.0 §3.6.2.4).
    func elementSize(_ component: ComponentType) -> Int {
        switch (self, component.size) {
        case (.mat2, 1): 8
        case (.mat3, 1): 12
        case (.mat3, 2): 24
        default: componentCount * component.size
        }
    }
}

/// A byte range inside one buffer, already checked against the buffer's length.
struct ByteRange {
    let buffer: Int
    let start: Int
    let length: Int
}

/// Where an accessor's elements live, after every range and alignment check passed: reading
/// element `count - 1` through `stride` stays inside `view`.
struct AccessorLayout {
    let component: ComponentType
    let element: ElementType
    let count: Int
    let view: ByteRange?
    let byteOffset: Int
    let stride: Int
    let sparse: SparseLayout?

    var elementSize: Int { element.elementSize(component) }
}

struct SparseLayout {
    let count: Int
    let indexComponent: ComponentType
    let indices: ByteRange
    let values: ByteRange
}

/// Reads validated accessors. Every read is bounds-checked again against the buffer it lands
/// in, so a validation bug becomes `.notGLTF`, never an out-of-bounds read.
struct AccessorReader {
    let buffers: [Data]

    /// The largest unsigned-integer component in the accessor's base data and its sparse values
    /// together. Readers differ on sparse (the converter's index reader ignores it), so a value
    /// is in range only if both are.
    func maxUnsigned(_ layout: AccessorLayout) throws(ModelLoadError) -> UInt32 {
        guard layout.component.isUnsignedInteger else { throw .notGLTF("integer accessor expected") }
        var maximum: UInt32 = 0
        if let view = layout.view {
            let perElement = layout.element.componentCount
            try forEachComponent(in: view, from: layout.byteOffset, elements: layout.count,
                                 stride: layout.stride, components: perElement, type: layout.component) {
                maximum = max(maximum, UInt32(truncatingIfNeeded: $0))
            }
        }
        if let sparse = layout.sparse {
            try forEachComponent(in: sparse.values, from: 0, elements: sparse.count,
                                 stride: layout.elementSize, components: layout.element.componentCount,
                                 type: layout.component) {
                maximum = max(maximum, UInt32(truncatingIfNeeded: $0))
            }
        }
        return maximum
    }

    /// Sparse indices must strictly increase and stay below the accessor's count.
    func checkSparseIndices(_ layout: AccessorLayout) throws(ModelLoadError) {
        guard let sparse = layout.sparse else { return }
        var previous: UInt64?
        var ordered = true
        try forEachComponent(in: sparse.indices, from: 0, elements: sparse.count,
                             stride: sparse.indexComponent.size, components: 1, type: sparse.indexComponent) {
            let index = UInt64($0)
            if let previous, index <= previous { ordered = false }
            if index >= UInt64(layout.count) { ordered = false }
            previous = index
        }
        guard ordered else { throw .notGLTF("sparse indices out of order or past the accessor") }
    }

    /// Minimum and maximum of a float SCALAR accessor over base and sparse values; `nil` when a
    /// value is not finite.
    func floatRange(_ layout: AccessorLayout) throws(ModelLoadError) -> ClosedRange<Float>? {
        guard layout.component == .float32, layout.element == .scalar else {
            throw .notGLTF("float scalar accessor expected")
        }
        var lower = Float.infinity
        var upper = -Float.infinity
        var finite = true
        let visit: (UInt64) -> Void = { bits in
            let value = Float(bitPattern: UInt32(truncatingIfNeeded: bits))
            if !value.isFinite { finite = false }
            lower = min(lower, value)
            upper = max(upper, value)
        }
        if let view = layout.view {
            try forEachComponent(in: view, from: layout.byteOffset, elements: layout.count,
                                 stride: layout.stride, components: 1, type: .uint32, visit)
        } else {
            visit(0)  // no buffer view: the base values are zeros
        }
        if let sparse = layout.sparse {
            try forEachComponent(in: sparse.values, from: 0, elements: sparse.count,
                                 stride: 4, components: 1, type: .uint32, visit)
        }
        return finite && lower <= upper ? lower...upper : nil
    }

    /// Calls `body` with each component, zero-extended, of `elements` elements laid out from
    /// `offset` inside `range` at `stride` bytes apart. Integer types only (floats are read as
    /// their bit pattern through `.uint32`).
    private func forEachComponent(
        in range: ByteRange, from offset: Int, elements: Int, stride: Int, components: Int,
        type: ComponentType, _ body: (UInt64) -> Void
    ) throws(ModelLoadError) {
        guard range.buffer >= 0, range.buffer < buffers.count else { throw .notGLTF("buffer index") }
        let size = type.size
        let lastByte = offset + (elements - 1) * stride + components * size
        guard elements >= 1, offset >= 0, range.start >= 0, lastByte <= range.length,
              range.start + range.length <= buffers[range.buffer].count
        else { throw .notGLTF("accessor read past its buffer view") }
        buffers[range.buffer].withUnsafeBytes { raw in
            let base = range.start + offset
            for element in 0..<elements {
                let elementStart = base + element * stride
                for component in 0..<components {
                    let at = elementStart + component * size
                    switch size {
                    case 1: body(UInt64(raw.load(fromByteOffset: at, as: UInt8.self)))
                    case 2: body(UInt64(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))))
                    default: body(UInt64(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))))
                    }
                }
            }
        }
    }
}
