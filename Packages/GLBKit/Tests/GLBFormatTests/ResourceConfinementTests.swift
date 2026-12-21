import Foundation
import Testing
@testable import GLBFormat

/// URIs through `ExternalResources.load`, the one path production reads a sibling file by.
@Suite struct ExternalResourceURIs {
    /// URIs that must load the file inside the folder at the given path.
    @Test(arguments: [
        ("a.bin", "a.bin"),
        ("sub/a.bin", "sub/a.bin"),
        ("./sub/./a.bin", "sub/a.bin"),
        ("tex%20ture.png", "tex ture.png"),
        // Decoded exactly once: "%252e%252e" names a file called "%2e%2e".
        ("%252e%252e/a.bin", "%2e%2e/a.bin"),
        ("caf\u{E9}.png", "caf\u{E9}.png"),
        ("cafe\u{301}.png", "cafe\u{301}.png"),
        ("..a/b..", "..a/b.."),
    ])
    func loadsRelativePathsInside(_ uri: String, _ path: String) throws {
        let folder = try TemporaryDirectory()
        try folder.write(Data(path.utf8), to: path)
        #expect(try load(uri, grantedFolder: folder.url) == Data(path.utf8))
    }

    /// Each URI is tried from `root/models`, beside `root/a.bin`: a reference that escaped the
    /// grant would find a file to read.
    @Test(arguments: [
        "", "/etc/hosts", "//example.invalid/a.bin", "file:///etc/hosts", "FILE:a.bin", "http://example.invalid/a",
        "https://example.invalid/a", "C:/a.bin", "..", "../a.bin", "sub/../../a.bin", "sub/..",
        "%2e%2e/a.bin", "%2E%2E/a.bin", ".%2e/a.bin", "a%2Fb.bin", "a%2fb.bin", "a%5Cb.bin", "a\\b.bin",
        "..\\a.bin", "a%00.bin", "a.bin?x=1", "a.bin#f", "sub//a.bin", "sub/", "%", "a%zz.bin",
        "\u{FF0E}\u{FF0E}/a.bin", "\u{2025}/a.bin", "a\u{0}.bin",
    ])
    func blocksAnythingThatCouldLeave(_ uri: String) throws {
        let root = try TemporaryDirectory()
        try root.write(Data("outside".utf8), to: "a.bin")
        let models = try root.write(Data("inside".utf8), to: "models/sub/a.bin")
            .deletingLastPathComponent().deletingLastPathComponent()
        #expect(failure { try load(uri, grantedFolder: models) } == .externalResourceBlocked)
    }

    @Test func containmentComparesWholeComponents() {
        let models = URL(fileURLWithPath: "/tmp/x/models")
        #expect(ResourceConfinement.isInsideOrEqual(URL(fileURLWithPath: "/tmp/x/models/a"), models))
        #expect(ResourceConfinement.isInsideOrEqual(models, models))
        #expect(!ResourceConfinement.isInsideOrEqual(URL(fileURLWithPath: "/tmp/x/models-evil/a"), models))
        #expect(!ResourceConfinement.isInsideOrEqual(URL(fileURLWithPath: "/tmp/x"), models))
    }

    private func load(_ uri: String, grantedFolder folder: URL) throws(ModelLoadError) -> Data {
        var resources = ExternalResources(modelURL: folder.appendingPathComponent("model.gltf"),
                                          folderAccess: folder, maxBytes: 1_000)
        return try resources.load(uri)
    }
}

@Suite struct ResourceConfinementRead {
    @Test func readsAFileInside() throws {
        let folder = try TemporaryDirectory()
        try folder.write(Data("abc".utf8), to: "sub/a.bin")
        #expect(try ResourceConfinement.read("sub/a.bin", in: folder.url, maxBytes: 10) == Data("abc".utf8))
    }

    @Test func missingFileIsAnUnreadableResource() throws {
        let folder = try TemporaryDirectory()
        #expect(throws: ModelLoadError.resourceUnreadable("errno 2 (No such file or directory)")) {
            try ResourceConfinement.read("absent.bin", in: folder.url, maxBytes: 10)
        }
    }

    @Test func fileOverTheCapIsOverBudget() throws {
        let folder = try TemporaryDirectory()
        try folder.write(Data(count: 11), to: "a.bin")
        #expect(failure { try ResourceConfinement.read("a.bin", in: folder.url, maxBytes: 10) } == .overBudget)
    }

    @Test func symlinkedFilePointingOutsideIsBlocked() throws {
        let folder = try TemporaryDirectory()
        let outside = try TemporaryDirectory()
        let secret = try outside.write(Data("secret".utf8), to: "secret.bin")
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("link.bin"),
                                                   withDestinationURL: secret)
        #expect(failure { try ResourceConfinement.read("link.bin", in: folder.url, maxBytes: 100) } == .externalResourceBlocked)
    }

    @Test func symlinkedDirectoryPointingOutsideIsBlocked() throws {
        let folder = try TemporaryDirectory()
        let outside = try TemporaryDirectory()
        try outside.write(Data("secret".utf8), to: "secret.bin")
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("sub"),
                                                   withDestinationURL: outside.url)
        #expect(failure { try ResourceConfinement.read("sub/secret.bin", in: folder.url, maxBytes: 100) }
                == .externalResourceBlocked)
    }

    @Test func fileSwappedForASymlinkBetweenReadsIsBlocked() throws {
        let folder = try TemporaryDirectory()
        let outside = try TemporaryDirectory()
        let secret = try outside.write(Data("secret".utf8), to: "secret.bin")
        let target = try folder.write(Data("fine".utf8), to: "a.bin")
        #expect(try ResourceConfinement.read("a.bin", in: folder.url, maxBytes: 100) == Data("fine".utf8))
        try FileManager.default.removeItem(at: target)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: secret)
        #expect(failure { try ResourceConfinement.read("a.bin", in: folder.url, maxBytes: 100) } == .externalResourceBlocked)
    }

    @Test func symlinkedBaseIsAccepted() throws {
        let real = try TemporaryDirectory()
        let links = try TemporaryDirectory()
        try real.write(Data("abc".utf8), to: "a.bin")
        let base = links.url.appendingPathComponent("base")
        try FileManager.default.createSymbolicLink(at: base, withDestinationURL: real.url)
        #expect(try ResourceConfinement.read("a.bin", in: base, maxBytes: 10) == Data("abc".utf8))
    }

    @Test func fifoIsBlockedWithoutBlockingTheReader() throws {
        let folder = try TemporaryDirectory()
        let fifo = folder.url.appendingPathComponent("pipe.bin")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        #expect(failure { try ResourceConfinement.read("pipe.bin", in: folder.url, maxBytes: 10) } == .externalResourceBlocked)
    }

    @Test func directoryIsBlocked() throws {
        let folder = try TemporaryDirectory()
        try folder.write(Data(), to: "sub/x")
        #expect(failure { try ResourceConfinement.read("sub", in: folder.url, maxBytes: 10) } == .externalResourceBlocked)
    }
}
