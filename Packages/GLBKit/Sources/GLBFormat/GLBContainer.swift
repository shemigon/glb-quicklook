import Foundation

/// The GLB binary container (glTF 2.0 §4.4): a 12-byte header, a JSON chunk, at most one BIN
/// chunk. Unknown chunk types are skipped, as the spec requires.
struct GLBContainer {
    let json: Data
    let bin: Data?

    static let magic: UInt32 = 0x4654_6C67        // "glTF"
    private static let jsonChunk: UInt32 = 0x4E4F_534A  // "JSON"
    private static let binChunk: UInt32 = 0x004E_4942   // "BIN\0"
    private static let headerLength = 12
    private static let chunkHeaderLength = 8

    static func hasMagic(_ data: Data) -> Bool {
        data.count >= 4 && data.readUInt32LE(at: 0) == magic
    }

    init(parsing data: Data) throws(ModelLoadError) {
        guard data.count >= Self.headerLength, Self.hasMagic(data) else {
            throw .notGLTF("missing GLB header")
        }
        guard data.readUInt32LE(at: 4) == 2 else { throw .notGLTF("GLB version is not 2") }
        guard Int(data.readUInt32LE(at: 8)) == data.count else {
            throw .notGLTF("GLB length does not match the file size")
        }
        var offset = Self.headerLength
        var json: Data?
        var bin: Data?
        while offset < data.count {
            guard data.count - offset >= Self.chunkHeaderLength else { throw .notGLTF("truncated GLB chunk header") }
            let length = Int(data.readUInt32LE(at: offset))
            let type = data.readUInt32LE(at: offset + 4)
            let start = offset + Self.chunkHeaderLength
            guard length % 4 == 0 else { throw .notGLTF("GLB chunk length is not 4-aligned") }
            guard length <= data.count - start else { throw .notGLTF("GLB chunk runs past the file") }
            // A slice shares the file's storage: no second copy of a file up to `maxFileBytes`.
            let body = data[(data.startIndex + start)..<(data.startIndex + start + length)]
            if json == nil {
                guard type == Self.jsonChunk else { throw .notGLTF("first GLB chunk is not JSON") }
                json = body
            } else if type == Self.binChunk {
                guard bin == nil else { throw .notGLTF("more than one GLB BIN chunk") }
                bin = body
            } else if type == Self.jsonChunk {
                throw .notGLTF("more than one GLB JSON chunk")
            }
            offset = start + length
        }
        guard let json else { throw .notGLTF("GLB has no JSON chunk") }
        self.json = json
        self.bin = bin
    }

    /// A GLB holding `json` (padded with spaces) and, when not empty, `bin` (padded with zeros).
    static func encode(json: Data, bin: Data) -> Data {
        let jsonLength = json.count.alignedUp(to: 4)
        let binLength = bin.count.alignedUp(to: 4)
        let binChunkLength = bin.isEmpty ? 0 : chunkHeaderLength + binLength
        let total = headerLength + chunkHeaderLength + jsonLength + binChunkLength
        var output = Data(capacity: total)
        output.appendUInt32LE(magic)
        output.appendUInt32LE(2)
        output.appendUInt32LE(UInt32(total))
        output.appendUInt32LE(UInt32(jsonLength))
        output.appendUInt32LE(jsonChunk)
        output.append(json)
        output.append(contentsOf: repeatElement(0x20, count: jsonLength - json.count))
        if !bin.isEmpty {
            output.appendUInt32LE(UInt32(binLength))
            output.appendUInt32LE(binChunk)
            output.append(bin)
            output.append(contentsOf: repeatElement(0, count: binLength - bin.count))
        }
        return output
    }
}

extension Data {
    /// Little-endian `UInt32` at `offset` from `startIndex`; the caller has checked the range.
    func readUInt32LE(at offset: Int) -> UInt32 {
        self[(startIndex + offset)..<(startIndex + offset + 4)].reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    func readUInt64LE(at offset: Int) -> UInt64 {
        self[(startIndex + offset)..<(startIndex + offset + 8)].reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

extension Int {
    func alignedUp(to alignment: Int) -> Int {
        (self + alignment - 1) / alignment * alignment
    }
}
