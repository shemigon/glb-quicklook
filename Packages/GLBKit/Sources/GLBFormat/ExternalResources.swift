import Foundation
import os

/// Every byte a model pulls in from outside its own JSON: `data:` URIs, files beside a `.gltf`
/// (only with a folder grant), counted against one byte budget before they are decoded or read.
struct ExternalResources {
    private let directory: URL
    private let folderAccess: URL?
    private(set) var bytesLoaded = 0
    private let maxBytes: Int
    private static let log = Log.logger("GLBFormat")

    /// - Parameters:
    ///   - modelURL: the `.gltf`/`.glb`; relative URIs resolve against its directory.
    ///   - folderAccess: the granted folder that directory must be inside, or `nil`.
    init(modelURL: URL, folderAccess: URL?, maxBytes: Int) {
        self.directory = modelURL.deletingLastPathComponent()
        self.folderAccess = folderAccess
        self.maxBytes = maxBytes
    }

    /// Counts bytes that arrived some other way (the GLB BIN chunk) against the budget.
    mutating func account(_ count: Int) throws(ModelLoadError) {
        guard count <= maxBytes - bytesLoaded else {
            throw .overBudget("buffers and images over \(maxBytes) bytes")
        }
        bytesLoaded += count
    }

    /// The bytes `uri` names. A relative file that is missing or cannot be read is
    /// `.resourceUnreadable`, so the caller decides whether that fails the model (a buffer) or not
    /// (an image).
    mutating func load(_ uri: String) throws(ModelLoadError) -> Data {
        if DataURI.isDataURI(uri) {
            let payload = try DataURI(uri)
            try account(payload.decodedLength)
            return try payload.decode()
        }
        // Syntax first: a network or escaping reference is blocked whether or not access exists.
        _ = try ResourceConfinement.pathSegments(of: uri)
        let folder = try grantedDirectory()
        do {
            let data = try ResourceConfinement.read(uri, in: folder, maxBytes: maxBytes - bytesLoaded)
            bytesLoaded += data.count
            return data
        } catch {
            // The error never carries the path, so the URI is logged here, redacted off this machine.
            Self.log.error("Can't load \(uri, privacy: .private): \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// The model's directory, if it lies inside the granted folder.
    private func grantedDirectory() throws(ModelLoadError) -> URL {
        guard let folderAccess else { throw .needsFolderAccess }
        let granted = try ResourceConfinement.canonicalDirectory(folderAccess)
        let modelDirectory = try ResourceConfinement.canonicalDirectory(directory)
        guard ResourceConfinement.isInsideOrEqual(modelDirectory, granted) else { throw .needsFolderAccess }
        return modelDirectory
    }
}

/// An RFC 2397 `data:` URI with a base64 payload — the only encoding glTF writers use for binary.
struct DataURI {
    private let payload: Substring

    static func isDataURI(_ uri: String) -> Bool {
        uri.prefix(5).lowercased() == "data:"
    }

    init(_ uri: String) throws(ModelLoadError) {
        guard let comma = uri.firstIndex(of: ",") else { throw .notGLTF("data URI without a comma") }
        let header = uri[uri.index(uri.startIndex, offsetBy: 5)..<comma]
        guard header.lowercased().hasSuffix(";base64") else { throw .notGLTF("data URI is not base64") }
        payload = uri[uri.index(after: comma)...]
        guard payload.utf8.count % 4 == 0 else { throw .notGLTF("data URI base64 length is not a multiple of 4") }
    }

    /// Exact decoded size, computed from the length alone so the budget is checked before decoding.
    var decodedLength: Int {
        let padding = payload.utf8.reversed().prefix(2).prefix { $0 == UInt8(ascii: "=") }.count
        return payload.utf8.count / 4 * 3 - padding
    }

    func decode() throws(ModelLoadError) -> Data {
        guard let data = Data(base64Encoded: String(payload)) else { throw .notGLTF("data URI is not valid base64") }
        return data
    }
}
