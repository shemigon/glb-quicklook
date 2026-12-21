import Foundation
import Testing
import UniformTypeIdentifiers
@testable import GLBFormat

/// Models that must load, written as the file they become.
enum PassingFixture: String, CaseIterable, Sendable {
    case triangleGLB, embeddedGLTF, pngTexture, jpegTexture, tiffLabelledPNG, ktx2Texture
    case meshoptUsedOnly, unknownExtensions, animated, quantizationRequired

    var name: String { self == .embeddedGLTF ? "model.gltf" : "model.glb" }

    func data() -> Data {
        var fixture = Fixture.triangle()
        switch self {
        case .triangleGLB: break
        case .embeddedGLTF: return fixture.embeddedGLTF()
        case .pngTexture: fixture.addTexturedMaterial(image: TestImages.encoded(.png))
        case .jpegTexture: fixture.addTexturedMaterial(image: TestImages.encoded(.jpeg), mimeType: "image/jpeg")
        case .tiffLabelledPNG: fixture.addTexturedMaterial(image: TestImages.encoded(.tiff))
        case .ktx2Texture:
            fixture.declare(ExtensionName.textureBasisu, required: true)
            fixture.addTexturedMaterial(image: TestImages.ktx2(width: 4, height: 4, layers: 0), mimeType: "image/ktx2")
            fixture.set(["textures", 0], ["extensions": [ExtensionName.textureBasisu: ["source": 0]]])
        case .meshoptUsedOnly:
            fixture.declare("EXT_meshopt_compression")
            fixture.set(["bufferViews", 1, "extensions", "EXT_meshopt_compression"],
                        ["buffer": 7, "byteLength": 1_000_000, "count": 3, "byteStride": 12, "mode": "ATTRIBUTES"])
        case .unknownExtensions:
            fixture.declare("KHR_materials_transmission")
            fixture.declare("VENDOR_private")
            fixture.declare(ExtensionName.materialsUnlit)
            fixture.json["extras"] = ["uri": "file:///etc/passwd"]
            fixture.json["materials"] = [["extensions": ["KHR_materials_transmission": ["transmissionTexture": ["index": 9]],
                                                         "KHR_materials_unlit": [String: Any]()]]]
            fixture.set(["meshes", 0, "primitives", 0, "material"], 0)
            fixture.set(["nodes", 0, "extensions", "VENDOR_private"], ["uri": "http://example.invalid/x"])
        case .animated: fixture.addAnimation(times: [0, 0.5, 1], outputCount: 3, name: "Wave")
        case .quantizationRequired: fixture.declare(ExtensionName.meshQuantization, required: true)
        }
        return fixture.glb()
    }
}

@Suite struct ValidatedGLTFOutput {
    @Test func triangleRoundTrips() throws {
        let result = try validate(Fixture.triangle().glb(), name: "Triangle.glb")
        #expect(try outputProblems(result.data) == [])
        #expect(result.summary == ModelSummary(
            fileName: "Triangle.glb", generator: "GLBFormatTests", meshCount: 1, primitiveCount: 1,
            triangleCount: 1, vertexCount: 3, materialCount: 0, textureCount: 0, nodeCount: 1,
            animationNames: [], renderNotes: []))
    }

    @Test(arguments: PassingFixture.allCases)
    func everyOutputIsSelfContainedAndInRange(_ fixture: PassingFixture) throws {
        let result = try validate(fixture.data(), name: fixture.name)
        #expect(try outputProblems(result.data) == [])
    }

    @Test func meshoptOnlyUsedIsStrippedWithANote() throws {
        let result = try validate(PassingFixture.meshoptUsedOnly.data())
        #expect(result.summary.renderNotes == [.extensionApproximated("EXT_meshopt_compression")])
        let json = try outputJSON(result)
        #expect(json["extensionsUsed"] == nil)
        #expect((json["bufferViews"] as? [[String: Any]])?[1]["extensions"] == nil)
    }

    @Test func unmodeledExtensionsAreStrippedAndModeledOnesKept() throws {
        let result = try validate(PassingFixture.unknownExtensions.data())
        #expect(Set(result.summary.renderNotes) == [.extensionApproximated("KHR_materials_transmission"),
                                                    .extensionApproximated("VENDOR_private")])
        let json = try outputJSON(result)
        let material = try #require((json["materials"] as? [[String: Any]])?.first)
        #expect((material["extensions"] as? [String: Any]).map { Set($0.keys) } == ["KHR_materials_unlit"])
        #expect((json["nodes"] as? [[String: Any]])?[0]["extensions"] == nil)
        #expect(json["extensionsUsed"] as? [String] == [ExtensionName.materialsUnlit])
    }

    @Test func tiffLabelledPNGIsDroppedNotDecoded() throws {
        let result = try validate(PassingFixture.tiffLabelledPNG.data())
        #expect(result.summary.renderNotes == [.extensionApproximated("image/tiff")])
        let json = try outputJSON(result)
        #expect(json["images"] == nil)
        #expect((json["textures"] as? [[String: Any]])?[0]["source"] == nil)
    }

    @Test func ktx2WithSupercompressionDataPastTheFileIsDropped() throws {
        var fixture = Fixture.triangle()
        fixture.declare(ExtensionName.textureBasisu)
        fixture.addTexturedMaterial(
            image: TestImages.ktx2(width: 4, height: 4, layers: 0, sgdByteLength: 1 << 40), mimeType: "image/ktx2"
        )
        fixture.set(["textures", 0], ["extensions": [ExtensionName.textureBasisu: ["source": 0]]])
        let result = try validate(fixture.glb())
        #expect(result.summary.renderNotes.contains { if case .resourceMissing = $0 { true } else { false } })
        #expect(try outputJSON(result)["images"] == nil)
    }

    @Test func imagesGetTheirSniffedMimeType() throws {
        let result = try validate(PassingFixture.jpegTexture.data())
        let image = try #require((try outputJSON(result)["images"] as? [[String: Any]])?.first)
        #expect(image["mimeType"] as? String == "image/jpeg")
    }

    @Test func requiredQuantizationIsKeptAndNoted() throws {
        let result = try validate(PassingFixture.quantizationRequired.data())
        #expect(try outputJSON(result)["extensionsRequired"] as? [String] == [ExtensionName.meshQuantization])
        #expect(result.summary.renderNotes == [.extensionApproximated(ExtensionName.meshQuantization)])
    }

    @Test func animationNamesAndInputRangeComeFromTheData() throws {
        var fixture = Fixture.triangle()
        fixture.addAnimation(times: [0, 0.5, 2], outputCount: 3, name: "Wave")
        fixture.addAnimation(times: [0, 1], outputCount: 2)
        let result = try validate(fixture.glb())
        #expect(result.summary.animationNames == ["Wave", "Animation 2"])
        let accessors = try #require(try outputJSON(result)["accessors"] as? [[String: Any]])
        // addAnimation claims max 1; the keys run to 2.
        #expect(accessors[2]["max"] as? [Double] == [2])
    }

    @Test func animationOverTheSampleBudgetIsSkipped() throws {
        var fixture = Fixture.triangle()
        fixture.addAnimation(times: [0, 1], outputCount: 2, name: "Short")
        fixture.addAnimation(times: [0, 1_000_000], outputCount: 2, name: "Endless")
        let result = try validate(fixture.glb())
        #expect(result.summary.animationNames == ["Short"])
        #expect(result.summary.renderNotes == [.animationSkipped("Endless")])
        #expect((try outputJSON(result)["animations"] as? [Any])?.count == 1)
    }

    @Test func zeroLengthAnimationIsChargedForEveryKeyItReads() throws {
        var fixture = Fixture.triangle()
        // Neither accessor has data, so both read as zeros: the clip lasts 0 s but holds 8M keys.
        let times = fixture.appendAccessor(["componentType": 5126, "count": 8_000_000, "type": "SCALAR"])
        let values = fixture.appendAccessor(["componentType": 5126, "count": 8_000_000, "type": "VEC3"])
        fixture.json["animations"] = [[
            "name": "Frozen",
            "samplers": [["input": times, "output": values]],
            "channels": [["sampler": 0, "target": ["node": 0, "path": "translation"]]],
        ]]
        let result = try validate(fixture.glb())
        #expect(result.summary.renderNotes == [.animationSkipped("Frozen")])
    }

    @Test func instancedMeshesCountEachDraw() throws {
        var fixture = Fixture.triangle()
        fixture.json["nodes"] = [["mesh": 0], ["mesh": 0]]
        fixture.json["scenes"] = [["nodes": [0, 1]]]
        #expect(try validate(fixture.glb()).summary.triangleCount == 2)
        var limits = Limits.preview
        limits.maxTriangles = 1
        #expect(try failure(fixture.glb(), limits: limits) == .overBudget)
    }

    private func outputJSON(_ result: ValidatedGLTF) throws -> [String: Any] {
        let container = try GLBContainer(parsing: result.data)
        return try #require(try JSONSerialization.jsonObject(with: container.json) as? [String: Any])
    }
}

@Suite struct GLBContainerInput {
    @Test func truncatedFileIsRejected() throws {
        let glb = Fixture.triangle().glb()
        #expect(try failure(glb.prefix(glb.count - 10)) == .notGLTF)
    }

    @Test func wrongMagicIsRejected() throws {
        var glb = Fixture.triangle().glb()
        glb[0] = UInt8(ascii: "x")
        #expect(try failure(glb) == .notGLTF)
    }

    @Test func headerLengthMustMatchTheFile() throws {
        var glb = Fixture.triangle().glb()
        glb.append(contentsOf: [0, 0, 0, 0])
        #expect(try failure(glb) == .notGLTF)
    }

    @Test func versionOneIsRejected() throws {
        var glb = Fixture.triangle().glb()
        glb[4] = 1
        #expect(try failure(glb) == .notGLTF)
    }

    @Test func fileOverTheSizeCapIsRejectedBeforeReading() throws {
        var limits = Limits.preview
        limits.maxFileBytes = 64
        #expect(try failure(Fixture.triangle().glb(), limits: limits) == .overBudget)
    }

    @Test func gltfThatIsNotUTF8JSONIsRejected() throws {
        #expect(try failure(Data([0xFF, 0xFE, 0x7B, 0x00, 0x7D, 0x00]), name: "model.gltf") == .notGLTF)
    }
}

@Suite struct ExternalResourcesInput {
    @Test func externalBinLoadsWithFolderAccess() throws {
        let directory = try TemporaryDirectory()
        let fixture = Fixture.triangle()
        try directory.write(fixture.bin, to: "data/tri.bin")
        let url = try directory.write(fixture.externalGLTF(binName: "data/tri.bin"), to: "tri.gltf")
        let result = try ValidatedGLTF(contentsOf: url, folderAccess: directory.url, limits: .preview,
                                       capabilities: .current())
        #expect(try outputProblems(result.data) == [])
        #expect(result.summary.triangleCount == 1)
    }

    @Test func externalBinWithoutFolderAccessNeedsIt() throws {
        let directory = try TemporaryDirectory()
        let fixture = Fixture.triangle()
        try directory.write(fixture.bin, to: "tri.bin")
        #expect(try failure(fixture.externalGLTF(binName: "tri.bin"), name: "model.gltf", in: directory) == .needsFolderAccess)
    }

    @Test func missingBufferIsAMissingResourceNotAnUnreadableModel() throws {
        let directory = try TemporaryDirectory()
        let gltf = Fixture.triangle().externalGLTF(binName: "absent.bin")
        #expect(try failure(gltf, name: "model.gltf", in: directory, folderAccess: directory.url) == .resourceUnreadable)
    }

    @Test func missingResourceErrorCarriesTheErrnoButNotThePath() throws {
        let directory = try TemporaryDirectory()
        let url = try directory.write(Fixture.triangle().externalGLTF(binName: "absent.bin"), to: "model.gltf")
        #expect(throws: ModelLoadError.resourceUnreadable("errno 2 (No such file or directory)")) {
            try ValidatedGLTF(contentsOf: url, folderAccess: directory.url, limits: .preview, capabilities: .current())
        }
    }

    @Test func bufferWithNoDataIsNotGLTF() throws {
        var fixture = Fixture.triangle()
        fixture.bin = Data()
        #expect(try failure(fixture.glb()) == .notGLTF)
    }

    @Test(arguments: ["http://example.invalid/tri.bin", "https://example.invalid/tri.bin", "//example.invalid/tri.bin",
                      "file:///etc/hosts", "../tri.bin", "/etc/hosts"])
    func escapingBufferURIIsBlocked(_ uri: String) throws {
        let directory = try TemporaryDirectory()
        let gltf = Fixture.triangle().externalGLTF(binName: uri)
        #expect(try failure(gltf, name: "model.gltf", in: directory, folderAccess: directory.url) == .externalResourceBlocked)
        #expect(try failure(gltf, name: "model.gltf", in: directory) == .externalResourceBlocked)
    }

    @Test func missingImageFailsOpen() throws {
        let directory = try TemporaryDirectory()
        var fixture = Fixture.triangle()
        fixture.json["images"] = [["uri": "textures/gone.png"]]
        fixture.json["textures"] = [["source": 0]]
        let url = try directory.write(fixture.embeddedGLTF(), to: "model.gltf")
        let result = try ValidatedGLTF(contentsOf: url, folderAccess: directory.url, limits: .preview,
                                       capabilities: .current())
        #expect(result.summary.renderNotes == [.resourceMissing("gone.png")])
        #expect(try outputProblems(result.data) == [])
    }

    @Test func externalImageIsEmbedded() throws {
        let directory = try TemporaryDirectory()
        var fixture = Fixture.triangle()
        fixture.json["images"] = [["uri": "tex%20ture.png"]]
        fixture.json["textures"] = [["source": 0]]
        try directory.write(TestImages.encoded(.png), to: "tex ture.png")
        let url = try directory.write(fixture.embeddedGLTF(), to: "model.gltf")
        let result = try ValidatedGLTF(contentsOf: url, folderAccess: directory.url, limits: .preview,
                                       capabilities: .current())
        #expect(result.summary.renderNotes == [])
        #expect(try outputProblems(result.data) == [])
    }

    @Test func grantOnASiblingWithASharedPrefixIsNotAccess() throws {
        let root = try TemporaryDirectory()
        let fixture = Fixture.triangle()
        try root.write(fixture.bin, to: "models-evil/tri.bin")
        let url = try root.write(fixture.externalGLTF(binName: "tri.bin"), to: "models-evil/tri.gltf")
        let grant = root.url.appendingPathComponent("models")
        try FileManager.default.createDirectory(at: grant, withIntermediateDirectories: true)
        #expect(throws: ModelLoadError.needsFolderAccess) {
            try ValidatedGLTF(contentsOf: url, folderAccess: grant, limits: .preview, capabilities: .current())
        }
    }
}

@Suite struct AnimationDisplayNames {
    @Test(arguments: [(nil, 0, "Animation 1"), ("", 2, "Animation 3"), ("Walk", 4, "Walk")] as [(String?, Int, String)])
    func clipWithoutANameIsNumberedFromOne(_ name: String?, _ index: Int, _ expected: String) {
        #expect(ModelSummary.animationDisplayName(name, index: index) == expected)
    }
}
