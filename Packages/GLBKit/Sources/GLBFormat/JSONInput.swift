import Foundation

/// The glTF JSON as one canonical object: parsed once by `JSONSerialization` after a depth and size
/// scan, and decoded into the typed `GLTFDocument` from that object's own re-serialization, so the
/// typed view that is validated and the object the output is built from cannot disagree (on a
/// duplicate key, say).
enum JSONInput {
    static func object(from json: Data, limits: Limits) throws(ModelLoadError) -> [String: Any] {
        try checkStructure(json, maxDepth: limits.maxJSONDepth, maxTokens: limits.maxJSONTokens)
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: stripByteOrderMark(json))
        } catch {
            throw .notGLTF("JSON does not parse: \(error.localizedDescription)")
        }
        guard let object = parsed as? [String: Any] else { throw .notGLTF("JSON root is not an object") }
        return object
    }

    static func document(from object: [String: Any]) throws(ModelLoadError) -> GLTFDocument {
        do {
            let canonical = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(GLTFDocument.self, from: canonical)
        } catch {
            throw .notGLTF("glTF structure: \(error)")
        }
    }

    /// Refuses JSON nested deeper than `maxDepth`, holding more than `maxTokens` values, or not
    /// UTF-8, before any parser sees it.
    static func checkStructure(_ json: Data, maxDepth: Int, maxTokens: Int) throws(ModelLoadError) {
        var depth = 0
        var tokens = 0
        var inString = false
        var escaped = false
        var tooDeep = false
        var tooMany = false
        var notUTF8 = false
        json.withUnsafeBytes { bytes in
            for byte in bytes {
                // UTF-16 and UTF-32 JSON, which `JSONSerialization` would otherwise accept.
                if byte == 0 { notUTF8 = true; return }
                if inString {
                    if escaped { escaped = false }
                    else if byte == UInt8(ascii: "\\") { escaped = true }
                    else if byte == UInt8(ascii: "\"") { inString = false }
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""): inString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                    tokens += 1
                    if depth > maxDepth { tooDeep = true; return }
                    if tokens > maxTokens { tooMany = true; return }
                case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
                case UInt8(ascii: ","):
                    tokens += 1
                    if tokens > maxTokens { tooMany = true; return }
                default: break
                }
            }
        }
        if notUTF8 { throw .notGLTF("JSON is not UTF-8") }
        if tooDeep { throw .overBudget("JSON nested deeper than \(maxDepth)") }
        if tooMany { throw .overBudget("JSON of more than \(maxTokens) values") }
    }

    private static func stripByteOrderMark(_ json: Data) -> Data {
        json.starts(with: [0xEF, 0xBB, 0xBF]) ? json.dropFirst(3) : json
    }
}
