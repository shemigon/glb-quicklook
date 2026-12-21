import Foundation
import Testing
@testable import GLBFormat

/// A glTF model built in code: a JSON object and the bytes of buffer 0. Starts as one indexed
/// triangle; tests edit the JSON or append buffer views to make the case they are about.
struct Fixture {
    var json: [String: Any]
    var bin: Data

    /// Indices (uint16 0, 1, 2) at 0, padded to 8; three float positions at 8.
    static func triangle() -> Fixture {
        var bin = Data()
        for index: UInt16 in [0, 1, 2] { bin.appendLE(index) }
        bin.append(contentsOf: [0, 0])
        for value: Float in [0, 0, 0, 1, 0, 0, 0, 1, 0] { bin.appendLE(value.bitPattern) }
        let json: [String: Any] = [
            "asset": ["version": "2.0", "generator": "GLBFormatTests"],
            "scene": 0,
            "scenes": [["nodes": [0]]],
            "nodes": [["mesh": 0, "name": "Triangle"]],
            "meshes": [["primitives": [["attributes": ["POSITION": 1], "indices": 0]]]],
            "accessors": [
                ["bufferView": 0, "componentType": 5123, "count": 3, "type": "SCALAR"],
                ["bufferView": 1, "componentType": 5126, "count": 3, "type": "VEC3",
                 "min": [0, 0, 0], "max": [1, 1, 0]],
            ],
            "bufferViews": [
                ["buffer": 0, "byteOffset": 0, "byteLength": 6, "target": 34963],
                ["buffer": 0, "byteOffset": 8, "byteLength": 36, "target": 34962],
            ],
            "buffers": [["byteLength": 44]],
        ]
        return Fixture(json: json, bin: bin)
    }

    /// Sets the value at a path of object keys (`String`) and array indices (`Int`), creating
    /// objects on the way; `nil` removes it.
    mutating func set(_ path: [any Sendable], _ value: Any?) {
        json = Self.setting(json, path[...], value) as? [String: Any] ?? json
    }

    /// Appends `bytes` to buffer 0 at a 4-byte boundary as a new buffer view; returns its index.
    mutating func appendBufferView(_ bytes: Data) -> Int {
        while bin.count % 4 != 0 { bin.append(0) }
        var views = json["bufferViews"] as? [[String: Any]] ?? []
        views.append(["buffer": 0, "byteOffset": bin.count, "byteLength": bytes.count])
        bin.append(bytes)
        json["bufferViews"] = views
        json["buffers"] = [["byteLength": bin.count]]
        return views.count - 1
    }

    /// Adds an image held in a buffer view and a material whose base color uses it.
    mutating func addTexturedMaterial(image bytes: Data, mimeType: String = "image/png") {
        let view = appendBufferView(bytes)
        json["images"] = [["bufferView": view, "mimeType": mimeType]]
        json["textures"] = [["source": 0]]
        json["materials"] = [["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]]
        set(["meshes", 0, "primitives", 0, "material"], 0)
    }

    /// Declares `name` in `extensionsUsed`, and in `extensionsRequired` when `required`.
    mutating func declare(_ name: String, required: Bool = false) {
        json["extensionsUsed"] = (json["extensionsUsed"] as? [String] ?? []) + [name]
        if required { json["extensionsRequired"] = (json["extensionsRequired"] as? [String] ?? []) + [name] }
    }

    func glb() -> Data {
        let json = try! JSONSerialization.data(withJSONObject: json)
        return GLBContainer.encode(json: json, bin: bin)
    }

    /// The model as `.gltf` JSON with buffer 0 as a base64 `data:` URI.
    func embeddedGLTF() -> Data {
        var copy = self
        copy.set(["buffers", 0, "uri"], "data:application/octet-stream;base64," + bin.base64EncodedString())
        return try! JSONSerialization.data(withJSONObject: copy.json)
    }

    /// The model as `.gltf` JSON whose buffer 0 is the file `binName` beside it.
    func externalGLTF(binName: String) -> Data {
        var copy = self
        copy.set(["buffers", 0, "uri"], binName)
        return try! JSONSerialization.data(withJSONObject: copy.json)
    }

    private static func setting(_ container: Any?, _ path: ArraySlice<any Sendable>, _ value: Any?) -> Any? {
        guard let key = path.first else { return value }
        let rest = path.dropFirst()
        if let index = key as? Int {
            var array = container as? [Any] ?? []
            while array.count <= index { array.append([String: Any]()) }
            array[index] = setting(array[index], rest, value) ?? [String: Any]()
            return array
        }
        var object = container as? [String: Any] ?? [:]
        object[key as! String] = setting(object[key as! String], rest, value)
        return object
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

/// A fresh directory per test, removed when the value is.
final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("GLBFormatTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ data: Data, to name: String) throws -> URL {
        let file = url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }
}

/// The case of a `ModelLoadError`, without its diagnostic text.
enum ErrorKind: Equatable, Sendable {
    case unreadable, resourceUnreadable, notGLTF, requiresExtension([String]), needsFolderAccess
    case externalResourceBlocked, overBudget, conversionFailed, cancelled

    init(_ error: ModelLoadError) {
        switch error {
        case .unreadable: self = .unreadable
        case .resourceUnreadable: self = .resourceUnreadable
        case .notGLTF: self = .notGLTF
        case .requiresExtension(let names): self = .requiresExtension(names)
        case .needsFolderAccess: self = .needsFolderAccess
        case .externalResourceBlocked: self = .externalResourceBlocked
        case .overBudget: self = .overBudget
        case .conversionFailed: self = .conversionFailed
        case .cancelled: self = .cancelled
        }
    }
}

/// Runs `ValidatedGLTF` on `data` written as `name` in `directory`, or in a fresh one.
func validate(
    _ data: Data, name: String = "model.glb", in directory: TemporaryDirectory? = nil, folderAccess: URL? = nil,
    limits: Limits = .preview,
    capabilities: Capabilities = .current(os: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0))
) throws -> ValidatedGLTF {
    let directory = try directory ?? TemporaryDirectory()
    let url = try directory.write(data, to: name)
    // The directory is removed on release, which may come right after its last use.
    return try withExtendedLifetime(directory) {
        try ValidatedGLTF(contentsOf: url, folderAccess: folderAccess, limits: limits, capabilities: capabilities)
    }
}

/// The `ModelLoadError` case `ValidatedGLTF` fails with on `data`, or `nil` when it succeeds.
func failure(
    _ data: Data, name: String = "model.glb", in directory: TemporaryDirectory? = nil, folderAccess: URL? = nil,
    limits: Limits = .preview,
    capabilities: Capabilities = .current(os: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0))
) throws -> ErrorKind? {
    let directory = try directory ?? TemporaryDirectory()
    let url = try directory.write(data, to: name)
    return withExtendedLifetime(directory) {
        failure { try ValidatedGLTF(contentsOf: url, folderAccess: folderAccess, limits: limits, capabilities: capabilities) }
    }
}

/// The `ModelLoadError` case `body` fails with, or `nil` when it succeeds. Any other error is a
/// test failure.
func failure<Value>(_ body: () throws -> Value) -> ErrorKind? {
    do {
        _ = try body()
        return nil
    } catch let error as ModelLoadError {
        return ErrorKind(error)
    } catch {
        Issue.record("not a ModelLoadError: \(error)")
        return nil
    }
}

/// Checks the invariants every output must hold; returns the problems found.
func outputProblems(_ output: Data) throws -> [String] {
    var problems: [String] = []
    let container = try GLBContainer(parsing: output)
    let json = try #require(try JSONSerialization.jsonObject(with: container.json) as? [String: Any])
    if containsKey("uri", in: json) { problems.append("a uri key survived") }
    let buffers = json["buffers"] as? [[String: Any]] ?? []
    if buffers.count > 1 { problems.append("more than one buffer") }
    let binLength = container.bin?.count ?? 0
    for (index, view) in (json["bufferViews"] as? [[String: Any]] ?? []).enumerated() {
        let offset = view["byteOffset"] as? Int ?? 0
        let length = view["byteLength"] as? Int ?? 0
        if view["buffer"] as? Int != 0 { problems.append("bufferView \(index) not in buffer 0") }
        if offset % 8 != 0 { problems.append("bufferView \(index) at \(offset), not 8-aligned") }
        if offset + length > binLength { problems.append("bufferView \(index) past the BIN chunk") }
    }
    for (index, image) in (json["images"] as? [[String: Any]] ?? []).enumerated()
    where image["bufferView"] == nil || image["mimeType"] == nil {
        problems.append("image \(index) without bufferView and mimeType")
    }
    // Every reference in range: the output must itself pass validation.
    do {
        _ = try validate(output)
    } catch {
        problems.append("output does not re-validate: \(error)")
    }
    return problems
}

private func containsKey(_ key: String, in value: Any) -> Bool {
    if let object = value as? [String: Any] {
        return object.keys.contains(key) || object.values.contains { containsKey(key, in: $0) }
    }
    if let array = value as? [Any] { return array.contains { containsKey(key, in: $0) } }
    return false
}

