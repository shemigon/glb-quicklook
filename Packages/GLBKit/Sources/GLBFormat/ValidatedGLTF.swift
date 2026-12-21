import Foundation

/// A glTF file that passed every structural check, re-encoded as one self-contained GLB with no
/// `uri` anywhere: every buffer merged into the BIN chunk, every image moved into a buffer view.
/// The only input the converter accepts, so nothing downstream ever resolves a path.
public struct ValidatedGLTF: Sendable {
    public let data: Data
    public let summary: ModelSummary

    /// - Parameter folderAccess: a folder the caller may read external resources from (the host
    ///   app's open-panel grant). `nil` in the extensions: external resources then fail with
    ///   `.needsFolderAccess`.
    public init(
        contentsOf url: URL, folderAccess: URL?, limits: Limits, capabilities: Capabilities
    ) throws(ModelLoadError) {
        let log = Log.logger("GLBFormat")
        do {
            let normalized = try Normalization(url: url, folderAccess: folderAccess, limits: limits,
                                               capabilities: capabilities).run()
            data = normalized.data
            summary = normalized.summary
            if summary.isApproximate {
                log.info("Loaded \(url.lastPathComponent, privacy: .private) with \(normalized.summary.renderNotes.count, privacy: .public) notes: \(String(describing: normalized.summary.renderNotes), privacy: .private)")
            }
        } catch {
            log.error("Rejected \(url.lastPathComponent, privacy: .private): \(String(describing: error), privacy: .private)")
            throw error
        }
    }
}

/// One run of read → strip → validate → re-encode.
private struct Normalization {
    let url: URL
    let folderAccess: URL?
    let limits: Limits
    let capabilities: Capabilities

    func run() throws(ModelLoadError) -> (data: Data, summary: ModelSummary) {
        let file = try FileReader.read(url, maxBytes: limits.maxFileBytes)
        let json: Data
        var bin: Data?
        if GLBContainer.hasMagic(file) {
            let container = try GLBContainer(parsing: file)
            json = Self.trimmingTrailingNulls(container.json)
            bin = container.bin
        } else if url.pathExtension.lowercased() == "glb" {
            throw .notGLTF("not a GLB file")
        } else {
            json = file
        }

        let parsed = try JSONInput.object(from: json, limits: limits)
        let policy = try ExtensionPolicy(root: parsed, capabilities: capabilities)
        let root = policy.strip(parsed)
        let document = try JSONInput.document(from: root)

        var resources = ExternalResources(modelURL: url, folderAccess: folderAccess, maxBytes: limits.maxTotalBufferBytes)
        let buffers = try loadBuffers(document, bin: &bin, resources: &resources)
        let reader = AccessorReader(buffers: buffers)
        let validator = DocumentValidator(document: document, limits: limits, reader: reader)
        let report = try validator.validate()

        var notes = policy.notes
        let images = try inspectImages(document, buffers: buffers, resources: &resources, notes: &notes)
        let skipped = skippedAnimations(document, validator: validator, report: report, notes: &notes)

        let output = OutputGLB(root: root, buffers: buffers, bufferViews: document.bufferViews ?? [],
                               images: images, skippedAnimations: skipped, inputRanges: report.inputRanges,
                               maxBytes: limits.maxTotalBufferBytes)
        let animations = (document.animations ?? []).enumerated().filter { !skipped.contains($0.offset) }
        let summary = ModelSummary(
            fileName: url.lastPathComponent,
            generator: document.asset.generator,
            meshCount: document.meshes?.count ?? 0,
            primitiveCount: report.primitiveCount,
            triangleCount: report.drawnTriangles,
            vertexCount: report.drawnVertices,
            materialCount: document.materials?.count ?? 0,
            textureCount: document.textures?.count ?? 0,
            nodeCount: document.nodes?.count ?? 0,
            animationNames: animations.enumerated().map { position, animation in
                ModelSummary.animationDisplayName(animation.element.name, index: position)
            },
            renderNotes: Self.unique(notes))
        return (try output.encode(), summary)
    }

    /// Each buffer's bytes, cut to its `byteLength`: the GLB BIN chunk for a first buffer with no
    /// `uri`, else what its URI names. A file it names that cannot be read is `.resourceUnreadable`;
    /// a buffer with no data that a buffer view uses is `.notGLTF`; an unused one becomes empty.
    private func loadBuffers(
        _ document: GLTFDocument, bin: inout Data?, resources: inout ExternalResources
    ) throws(ModelLoadError) -> [Data] {
        let buffers = document.buffers ?? []
        var declared = 0
        for buffer in buffers {
            guard buffer.byteLength >= 1 else { throw .notGLTF("buffer byteLength \(buffer.byteLength)") }
            let (sum, overflow) = declared.addingReportingOverflow(buffer.byteLength)
            guard !overflow, sum <= limits.maxTotalBufferBytes else { throw .overBudget("buffers over \(limits.maxTotalBufferBytes) bytes") }
            declared = sum
        }
        let used = Set((document.bufferViews ?? []).map(\.buffer))
        var loaded: [Data] = []
        for (index, buffer) in buffers.enumerated() {
            var data: Data?
            if let uri = buffer.uri {
                data = try resources.load(uri)
            } else if index == 0, let chunk = bin {
                try resources.account(chunk.count)
                data = chunk
                bin = nil
            }
            guard let data else {
                guard !used.contains(index) else { throw .notGLTF("buffer \(index) has no data") }
                loaded.append(Data())
                continue
            }
            guard data.count >= buffer.byteLength else { throw .notGLTF("buffer \(index) shorter than its byteLength") }
            loaded.append(data.prefix(buffer.byteLength))
        }
        return loaded
    }

    /// Every image that passes `ImageInspector`, in file order. A missing external file, a
    /// corrupt header or a format outside the allowlist drops the image (its textures lose the
    /// reference) with a render note: its bytes never reach a decoder, so dropping is safe.
    /// Over-size images fail the model.
    private func inspectImages(
        _ document: GLTFDocument, buffers: [Data], resources: inout ExternalResources,
        notes: inout [ModelSummary.RenderNote]
    ) throws(ModelLoadError) -> [KeptImage] {
        var kept: [KeptImage] = []
        var totalPixels = 0
        for (index, image) in (document.images ?? []).enumerated() {
            let name = Self.displayName(of: image, index: index)
            let bytes: Data
            let source: KeptImage.Source
            if let view = image.bufferView, let views = document.bufferViews, views.indices.contains(view) {
                let bufferView = views[view]
                let buffer = buffers[bufferView.buffer]
                let start = buffer.startIndex + (bufferView.byteOffset ?? 0)
                bytes = buffer[start..<(start + bufferView.byteLength)]
                source = .bufferView(view)
            } else if let uri = image.uri {
                do {
                    bytes = try resources.load(uri)
                } catch .resourceUnreadable {
                    notes.append(.resourceMissing(name))
                    continue
                }
                source = .bytes(bytes)
            } else {
                throw .notGLTF("image \(index) has no data")
            }
            switch try ImageInspector.inspect(bytes, limits: limits) {
            case .accepted(let kind, let pixels):
                totalPixels += pixels
                guard totalPixels <= limits.maxTotalImagePixels else { throw .overBudget("\(totalPixels) image pixels") }
                kept.append(KeptImage(index: index, kind: kind, source: source))
            case .unsupported(let label):
                notes.append(.extensionApproximated(label))
            case .corrupt:
                notes.append(.resourceMissing(name))
            }
        }
        return kept
    }

    /// Animations whose resampling would push the total past `maxAnimationSamples`, in file
    /// order: the model still renders, without them.
    private func skippedAnimations(
        _ document: GLTFDocument, validator: DocumentValidator, report: DocumentValidator.Report,
        notes: inout [ModelSummary.RenderNote]
    ) -> Set<Int> {
        var skipped = Set<Int>()
        var total = 0.0
        for (index, animation) in (document.animations ?? []).enumerated() {
            let cost = validator.sampleCost(of: animation, inputRanges: report.inputRanges,
                                            layouts: report.layouts, meshes: report.meshes)
            if total + cost <= Double(limits.maxAnimationSamples) {
                total += cost
            } else {
                skipped.insert(index)
                notes.append(.animationSkipped(ModelSummary.animationDisplayName(animation.name, index: index)))
            }
        }
        return skipped
    }

    private static func displayName(of image: GLTFDocument.Image, index: Int) -> String {
        if let name = image.name { return name }
        if let uri = image.uri, !DataURI.isDataURI(uri) {
            let last = uri.split(separator: "/").last.map(String.init) ?? uri
            return last.removingPercentEncoding ?? last
        }
        return "Image \(index + 1)"
    }

    /// Some writers pad the GLB JSON chunk with NULs instead of spaces.
    private static func trimmingTrailingNulls(_ json: Data) -> Data {
        var end = json.endIndex
        while end > json.startIndex, json[end - 1] == 0 { end -= 1 }
        return json[json.startIndex..<end]
    }

    private static func unique(_ notes: [ModelSummary.RenderNote]) -> [ModelSummary.RenderNote] {
        var seen = Set<ModelSummary.RenderNote>()
        return notes.filter { seen.insert($0).inserted }
    }
}
