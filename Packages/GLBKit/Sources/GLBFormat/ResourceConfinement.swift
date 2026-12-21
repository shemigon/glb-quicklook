import Foundation

/// Reads the external resources a `.gltf` names, confined to one granted folder.
enum ResourceConfinement {
    /// Reads at most `maxBytes` of the regular file a relative URI reference names inside
    /// `folder`, never following a symlink.
    ///
    /// Each path component is opened with `O_NOFOLLOW` relative to its parent's descriptor, so a
    /// symlink anywhere below the base, or a file swapped for one while it is opened, fails.
    /// A URI that is not a plain relative path staying inside `folder`, a symlink or a non-regular
    /// file is `.externalResourceBlocked`; a missing or unreadable file is `.resourceUnreadable`;
    /// a file over `maxBytes` is `.overBudget`.
    static func read(_ uri: String, in folder: URL, maxBytes: Int) throws(ModelLoadError) -> Data {
        let segments = try pathSegments(of: uri)
        let base = try canonicalDirectory(folder)
        var fd = base.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        }
        guard fd >= 0 else { throw .resourceUnreadable(Self.describe(errno: errno)) }
        for (position, segment) in segments.enumerated() {
            let isLast = position == segments.count - 1
            let flags = isLast
                ? O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
                : O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            let next = openat(fd, segment, flags)
            let openError = errno
            close(fd)
            guard next >= 0 else { throw error(forOpenErrno: openError) }
            fd = next
        }
        defer { close(fd) }
        return try FileReader.read(descriptor: fd, maxBytes: maxBytes, notRegular: .externalResourceBlocked,
                                   unreadable: { .resourceUnreadable(Self.describe(errno: $0)) })
    }

    /// The decoded path segments of a relative URI reference, or `.externalResourceBlocked`.
    /// `.` segments are dropped; everything that could leave the base or name another host is
    /// refused rather than cleaned.
    static func pathSegments(of uri: String) throws(ModelLoadError) -> [String] {
        guard !uri.isEmpty,
              !uri.hasPrefix("/"),             // absolute path, or `//host` network reference
              !hasScheme(uri),                 // `file:`, `http:`, `data:`, `C:` …
              !uri.contains("\\"), !uri.contains("?"), !uri.contains("#"),
              !uri.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        else { throw .externalResourceBlocked }

        var segments: [String] = []
        for raw in uri.split(separator: "/", omittingEmptySubsequences: false) {
            let lowered = raw.lowercased()
            guard !raw.isEmpty,
                  !lowered.contains("%2f"), !lowered.contains("%5c"), !lowered.contains("%00"),
                  let decoded = String(raw).removingPercentEncoding,
                  !decoded.isEmpty,
                  !decoded.contains("/"), !decoded.contains("\\"), !decoded.contains("\0")
            else { throw .externalResourceBlocked }
            let forms = [decoded, decoded.precomposedStringWithCanonicalMapping,
                         decoded.decomposedStringWithCanonicalMapping,
                         decoded.precomposedStringWithCompatibilityMapping,
                         decoded.decomposedStringWithCompatibilityMapping]
            guard !forms.contains(where: { $0.unicodeScalars.elementsEqual("..".unicodeScalars) }) else {
                throw .externalResourceBlocked
            }
            if decoded.unicodeScalars.elementsEqual(".".unicodeScalars) { continue }
            segments.append(decoded)
        }
        guard !segments.isEmpty else { throw .externalResourceBlocked }
        return segments
    }

    /// `folder` with every symlink resolved once (`realpath`), so a symlinked base is accepted
    /// and containment is judged on the real path.
    static func canonicalDirectory(_ folder: URL) throws(ModelLoadError) -> URL {
        let real = folder.withUnsafeFileSystemRepresentation { path -> String? in
            guard let path, let resolved = realpath(path, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
        guard let real else { throw .unreadable }
        return URL(fileURLWithPath: real, isDirectory: true)
    }

    /// Whether `inner` is `outer` or below it, by path components (so `/a/models2` is not
    /// inside `/a/models`). Both must already be canonical: `standardizedFileURL` is not used
    /// because it drops `/private` from an existing directory but not from a file below it.
    static func isInsideOrEqual(_ inner: URL, _ outer: URL) -> Bool {
        inner.pathComponents.starts(with: outer.pathComponents)
    }

    /// RFC 3986 scheme: a letter, then letters, digits, `+`, `-` or `.`, then `:`.
    private static func hasScheme(_ uri: String) -> Bool {
        guard let colon = uri.firstIndex(of: ":") else { return false }
        let scheme = uri[..<colon]
        guard let first = scheme.unicodeScalars.first, first.isASCIILetter else { return false }
        return scheme.unicodeScalars.allSatisfy { $0.isASCIILetter || ("0"..."9").contains($0) || "+-.".unicodeScalars.contains($0) }
    }

    private static func error(forOpenErrno code: Int32) -> ModelLoadError {
        switch code {
        case ELOOP, ENOTDIR: .externalResourceBlocked   // a symlink, or a file used as a directory
        default: .resourceUnreadable(describe(errno: code))
        }
    }

    /// The errno as text, never the path: `ModelLoadError` payloads are logged `.public`.
    private static func describe(errno code: Int32) -> String {
        "errno \(code) (\(String(cString: strerror(code))))"
    }
}

private extension Unicode.Scalar {
    var isASCIILetter: Bool { ("a"..."z").contains(self) || ("A"..."Z").contains(self) }
}
