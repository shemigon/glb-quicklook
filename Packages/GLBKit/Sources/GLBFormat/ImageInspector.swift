import Foundation
import ImageIO

/// Identifies an image by its bytes and reads its size from the header alone. Only PNG, JPEG and
/// WebP (through ImageIO, after their signature matched) and KTX2 (parsed here) pass; nothing
/// else ever reaches a decoder.
enum ImageInspector {
    enum Kind: Equatable {
        case png, jpeg, webp, ktx2

        var mimeType: String {
            switch self {
            case .png: "image/png"
            case .jpeg: "image/jpeg"
            case .webp: "image/webp"
            case .ktx2: "image/ktx2"
            }
        }

        fileprivate var uniformTypeIdentifier: String {
            switch self {
            case .png: "public.png"
            case .jpeg: "public.jpeg"
            case .webp: "org.webmproject.webp"
            case .ktx2: "public.ktx2"
            }
        }
    }

    enum Verdict: Equatable {
        case accepted(Kind, pixels: Int)
        /// Not an allowed format; the label names what it looks like (for the render note).
        case unsupported(String)
        /// An allowed signature with a header ImageIO or the KTX2 parser rejects.
        case corrupt
    }

    static func inspect(_ bytes: Data, limits: Limits) throws(ModelLoadError) -> Verdict {
        guard let kind = signature(of: bytes) else { return .unsupported(label(of: bytes)) }
        if kind == .ktx2 {
            return try KTX2Header.inspect(bytes, limits: limits)
        }
        if kind == .png {
            // ImageIO reports no properties at all for a PNG over its own size limit, which
            // would read as corrupt; the IHDR size is checked here first so it is over budget.
            guard bytes.count >= 24, bytes.dropFirst(12).starts(with: Array("IHDR".utf8)) else { return .corrupt }
            let width = Int(UInt32(bigEndianAt: 16, in: bytes)), height = Int(UInt32(bigEndianAt: 20, in: bytes))
            try checkPixels(width: width, height: height, limits: limits)
        }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == kind.uniformTypeIdentifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0
        else { return .corrupt }
        return .accepted(kind, pixels: try checkPixels(width: width, height: height, limits: limits))
    }

    @discardableResult
    private static func checkPixels(width: Int, height: Int, limits: Limits) throws(ModelLoadError) -> Int {
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixels <= limits.maxImagePixels else { throw .overBudget("image of \(width)×\(height) pixels") }
        return pixels
    }

    private static func signature(of bytes: Data) -> Kind? {
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if bytes.count >= 12, bytes.starts(with: Array("RIFF".utf8)),
           bytes.dropFirst(8).starts(with: Array("WEBP".utf8)) { return .webp }
        if bytes.starts(with: KTX2Header.identifier) { return .ktx2 }
        return nil
    }

    /// A short name for a format that is not allowed, for `RenderNote.extensionApproximated`.
    private static func label(of bytes: Data) -> String {
        if bytes.starts(with: [0x49, 0x49, 0x2A, 0x00]) || bytes.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) { return "image/tiff" }
        if bytes.count >= 12, bytes.dropFirst(4).starts(with: Array("ftyp".utf8)) { return "image/heic" }
        if bytes.starts(with: Array("GIF8".utf8)) { return "image/gif" }
        if bytes.starts(with: Array("BM".utf8)) { return "image/bmp" }
        return "image/unknown"
    }
}

/// The KTX 2.0 header and level index, parsed without libktx, so a texture's dimensions and
/// decoded size are bounded before libktx allocates for it.
enum KTX2Header {
    static let identifier: [UInt8] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let levelIndexOffset = 80
    private static let levelEntryLength = 24

    static func inspect(_ bytes: Data, limits: Limits) throws(ModelLoadError) -> ImageInspector.Verdict {
        guard bytes.count >= levelIndexOffset else { return .corrupt }
        let field = { (index: Int) in Int(bytes.readUInt32LE(at: 12 + index * 4)) }
        let width = field(2), height = field(3), depth = field(4)
        let layers = field(5), faces = field(6), levels = field(7), supercompression = field(8)
        guard width >= 1, faces == 1 || faces == 6, (0...3).contains(supercompression), levels <= 32 else {
            return .corrupt
        }
        var pixels = 1
        for dimension in [width, max(height, 1), max(depth, 1), max(layers, 1), faces] {
            let (product, overflow) = pixels.multipliedReportingOverflow(by: dimension)
            guard !overflow, product <= limits.maxImagePixels else {
                throw .overBudget("KTX2 texture of \(width)×\(height)×\(depth), \(layers) layers, \(faces) faces")
            }
            pixels = product
        }
        // Data format descriptor, key/value data and supercompression global data.
        // dfd and kvd are UInt32 pairs at bytes 48–63; sgd is a UInt64 pair at bytes 64–79.
        let sections = [(field(9), field(10)), (field(11), field(12)),
                        (Int(clamping: bytes.readUInt64LE(at: 64)), Int(clamping: bytes.readUInt64LE(at: 72)))]
        let levelCount = max(levels, 1)
        guard levelIndexOffset + levelCount * levelEntryLength <= bytes.count,
              sections.allSatisfy({ isInside(offset: $0.0, length: $0.1, total: bytes.count) })
        else { return .corrupt }
        var uncompressed = 0
        for level in 0..<levelCount {
            let entry = levelIndexOffset + level * levelEntryLength
            let offset = bytes.readUInt64LE(at: entry), length = bytes.readUInt64LE(at: entry + 8)
            let decoded = bytes.readUInt64LE(at: entry + 16)
            guard offset <= UInt64(bytes.count), length <= UInt64(bytes.count),
                  isInside(offset: Int(offset), length: Int(length), total: bytes.count),
                  decoded <= UInt64(limits.maxTotalBufferBytes)
            else { return .corrupt }
            uncompressed += Int(decoded)
            guard uncompressed <= limits.maxTotalBufferBytes else { throw .overBudget("KTX2 texture of \(uncompressed) bytes") }
        }
        return .accepted(.ktx2, pixels: pixels)
    }

    private static func isInside(offset: Int, length: Int, total: Int) -> Bool {
        offset >= 0 && length >= 0 && offset <= total && length <= total - offset
    }
}

private extension UInt32 {
    /// Big-endian value at `offset` from `bytes.startIndex`; the caller has checked the range.
    init(bigEndianAt offset: Int, in bytes: Data) {
        let start = bytes.startIndex + offset
        self = bytes[start..<(start + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }
}
