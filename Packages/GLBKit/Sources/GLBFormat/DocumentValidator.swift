import Foundation

/// Checks every structural invariant GLTFKit2, cgltf (whose `cgltf_validate` GLTFKit2 never
/// calls) and the converter trust: indices in range, byte ranges inside their buffers with
/// overflow-checked arithmetic, alignment, value ranges of index and joint data, a node forest
/// within the depth cap, and the counts in `Limits`. A violation is `.notGLTF`; a cap is
/// `.overBudget`.
struct DocumentValidator {
    let document: GLTFDocument
    let limits: Limits
    let reader: AccessorReader

    /// What later stages need from a document that passed.
    struct Report {
        var layouts: [AccessorLayout] = []
        var meshes: [MeshStats] = []
        var drawnTriangles = 0
        var drawnVertices = 0
        /// `MeshStats.vertexCost` summed over every node drawing a mesh, checked against `maxVertices`.
        var drawnVertexCost = 0
        var primitiveCount = 0
        /// Time range of each accessor used as an animation input, by accessor index.
        var inputRanges: [Int: ClosedRange<Float>] = [:]
    }

    struct MeshStats {
        var triangles = 0
        var vertices = 0
        /// Vertices the converter builds for the mesh: each primitive's count once for its own
        /// attributes and once per morph target.
        var vertexCost = 0
        var morphTargets = 0
        /// JOINTS_n accessors of every primitive, checked against the skin of each node using it.
        var jointAccessors: [Int] = []
    }

    var nodes: [GLTFDocument.Node] { document.nodes ?? [] }
    var accessors: [GLTFDocument.Accessor] { document.accessors ?? [] }
    var bufferViews: [GLTFDocument.BufferView] { document.bufferViews ?? [] }

    func validate() throws(ModelLoadError) -> Report {
        try checkCounts()
        var report = Report()
        try checkBufferViews()
        report.layouts = try accessors.indices.map { (index) throws(ModelLoadError) in try layout(ofAccessor: index) }
        try checkImagesTexturesMaterials()
        var maxValues: [Int: UInt32] = [:]
        report.meshes = try (document.meshes ?? []).map { (mesh) throws(ModelLoadError) in
            try stats(of: mesh, layouts: report.layouts, maxValues: &maxValues, primitives: &report.primitiveCount)
        }
        try checkSkins(layouts: report.layouts)
        let parents = try checkNodeForest()
        try checkNodes(report: report, maxValues: &maxValues)
        try checkScenes(parents: parents)
        try checkCameras()
        try checkLights()
        report.inputRanges = try checkAnimations(layouts: report.layouts, meshes: report.meshes)
        for node in nodes {
            guard let mesh = node.mesh else { continue }
            report.drawnTriangles = try sum(report.drawnTriangles, report.meshes[mesh].triangles)
            report.drawnVertices = try sum(report.drawnVertices, report.meshes[mesh].vertices)
            report.drawnVertexCost = try sum(report.drawnVertexCost, report.meshes[mesh].vertexCost)
        }
        guard report.drawnTriangles <= limits.maxTriangles else {
            throw .overBudget("\(report.drawnTriangles) triangles")
        }
        guard report.drawnVertexCost <= limits.maxVertices else {
            throw .overBudget("\(report.drawnVertexCost) vertices, morph targets included")
        }
        return report
    }

    // MARK: - Counts, buffers, accessors

    private func checkCounts() throws(ModelLoadError) {
        let counts = [("nodes", nodes.count, limits.maxNodes),
                      ("meshes", document.meshes?.count ?? 0, limits.maxMeshes),
                      ("materials", document.materials?.count ?? 0, limits.maxMaterials),
                      ("animations", document.animations?.count ?? 0, limits.maxAnimations)]
        for (name, count, limit) in counts where count > limit {
            throw .overBudget("\(count) \(name)")
        }
        let version = document.asset.version.split(separator: ".").first
        guard version == "2" else { throw .notGLTF("asset.version \(document.asset.version)") }
        if let minVersion = document.asset.minVersion {
            guard minVersion == "2.0" else { throw .notGLTF("asset.minVersion \(minVersion)") }
        }
    }

    private func checkBufferViews() throws(ModelLoadError) {
        let buffers = document.buffers ?? []
        for buffer in buffers {
            try require(buffer.byteLength >= 1, "buffer byteLength")
        }
        for view in bufferViews {
            try requireIndex(view.buffer, below: buffers.count, "bufferView.buffer")
            let offset = view.byteOffset ?? 0
            try require(offset >= 0 && view.byteLength >= 1, "bufferView range")
            try require(try sum(offset, view.byteLength) <= buffers[view.buffer].byteLength,
                        "bufferView past the end of its buffer")
            if let stride = view.byteStride {
                try require((4...252).contains(stride) && stride % 4 == 0, "bufferView.byteStride \(stride)")
            }
            if let target = view.target {
                try require(target == 34962 || target == 34963, "bufferView.target")
            }
        }
    }

    private func range(ofBufferView index: Int) -> ByteRange {
        let view = bufferViews[index]
        return ByteRange(buffer: view.buffer, start: view.byteOffset ?? 0, length: view.byteLength)
    }

    private func layout(ofAccessor index: Int) throws(ModelLoadError) -> AccessorLayout {
        let accessor = accessors[index]
        guard let component = ComponentType(rawValue: accessor.componentType),
              let element = ElementType(rawValue: accessor.type)
        else { throw .notGLTF("accessor \(index) type") }
        try require(accessor.count >= 1, "accessor \(index) count")
        guard accessor.count <= limits.maxAccessorElements else {
            throw .overBudget("accessor of \(accessor.count) elements")
        }
        if accessor.normalized == true {
            try require(component != .float32 && component != .uint32, "accessor \(index) normalized")
        }
        for bound in [accessor.min, accessor.max] {
            if let bound { try require(bound.count == element.componentCount, "accessor \(index) min/max") }
        }
        let elementSize = element.elementSize(component)
        let byteOffset = accessor.byteOffset ?? 0
        var view: ByteRange?
        var stride = elementSize
        if let viewIndex = accessor.bufferView {
            try requireIndex(viewIndex, below: bufferViews.count, "accessor.bufferView")
            let bufferView = bufferViews[viewIndex]
            stride = bufferView.byteStride ?? elementSize
            try require(stride >= elementSize, "accessor \(index) elements overlap their stride")
            try require(byteOffset >= 0, "accessor \(index) misaligned")
            let absoluteOffset = try sum(bufferView.byteOffset ?? 0, byteOffset)
            try require(byteOffset % component.size == 0 && absoluteOffset % component.size == 0,
                        "accessor \(index) misaligned")
            let end = try sum(sum(byteOffset, product(accessor.count - 1, stride)), elementSize)
            try require(end <= bufferView.byteLength, "accessor \(index) runs past its bufferView")
            view = range(ofBufferView: viewIndex)
        } else {
            try require(accessor.byteOffset == nil || byteOffset == 0, "accessor \(index) byteOffset without bufferView")
        }
        let sparse = try accessor.sparse.map { (sparse) throws(ModelLoadError) in
            try layout(ofSparse: sparse, accessor: index, count: accessor.count, elementSize: elementSize,
                       component: component)
        }
        let layout = AccessorLayout(component: component, element: element, count: accessor.count, view: view,
                                    byteOffset: byteOffset, stride: stride, sparse: sparse)
        try reader.checkSparseIndices(layout)
        return layout
    }

    private func layout(
        ofSparse sparse: GLTFDocument.Sparse, accessor: Int, count: Int, elementSize: Int, component: ComponentType
    ) throws(ModelLoadError) -> SparseLayout {
        try require((1...count).contains(sparse.count), "accessor \(accessor) sparse.count")
        guard let indexComponent = ComponentType(rawValue: sparse.indices.componentType),
              indexComponent.isUnsignedInteger
        else { throw .notGLTF("accessor \(accessor) sparse index type") }
        let indices = try sparseRange(view: sparse.indices.bufferView, offset: sparse.indices.byteOffset ?? 0,
                                      length: product(sparse.count, indexComponent.size), alignment: indexComponent.size)
        let values = try sparseRange(view: sparse.values.bufferView, offset: sparse.values.byteOffset ?? 0,
                                     length: product(sparse.count, elementSize), alignment: component.size)
        return SparseLayout(count: sparse.count, indexComponent: indexComponent, indices: indices, values: values)
    }

    private func sparseRange(view index: Int, offset: Int, length: Int, alignment: Int) throws(ModelLoadError) -> ByteRange {
        try requireIndex(index, below: bufferViews.count, "sparse bufferView")
        let view = bufferViews[index]
        try require(view.byteStride == nil, "sparse bufferView with byteStride")
        try require(offset >= 0, "sparse data misaligned")
        try require(try sum(view.byteOffset ?? 0, offset) % alignment == 0, "sparse data misaligned")
        try require(try sum(offset, length) <= view.byteLength, "sparse data runs past its bufferView")
        return ByteRange(buffer: view.buffer, start: (view.byteOffset ?? 0) + offset, length: length)
    }

    // MARK: - Images, textures, materials

    private func checkImagesTexturesMaterials() throws(ModelLoadError) {
        let images = document.images ?? []
        for image in images {
            try require((image.uri == nil) != (image.bufferView == nil), "image needs exactly one of uri and bufferView")
            if let view = image.bufferView { try requireIndex(view, below: bufferViews.count, "image.bufferView") }
        }
        let magFilters: Set = [9728, 9729]
        let minFilters: Set = [9728, 9729, 9984, 9985, 9986, 9987]
        let wraps: Set = [33071, 33648, 10497]
        for sampler in document.samplers ?? [] {
            try require(sampler.magFilter.map(magFilters.contains) ?? true, "sampler.magFilter")
            try require(sampler.minFilter.map(minFilters.contains) ?? true, "sampler.minFilter")
            try require(sampler.wrapS.map(wraps.contains) ?? true, "sampler.wrapS")
            try require(sampler.wrapT.map(wraps.contains) ?? true, "sampler.wrapT")
        }
        let textures = document.textures ?? []
        for texture in textures {
            try requireIndex(texture.sampler, below: document.samplers?.count ?? 0, "texture.sampler")
            try requireIndex(texture.source, below: images.count, "texture.source")
            try requireIndex(texture.extensions?.basisu?.source, below: images.count, "KHR_texture_basisu.source")
            try requireIndex(texture.extensions?.webp?.source, below: images.count, "EXT_texture_webp.source")
        }
        for material in document.materials ?? [] {
            for info in material.textureInfos {
                try requireIndex(info.index, below: textures.count, "material texture index")
                try require((info.texCoord ?? 0) >= 0, "textureInfo.texCoord")
                try require((info.extensions?.textureTransform?.texCoord ?? 0) >= 0, "KHR_texture_transform.texCoord")
            }
            if let mode = material.alphaMode {
                try require(["OPAQUE", "MASK", "BLEND"].contains(mode), "material.alphaMode")
            }
        }
    }

    // MARK: - Helpers

    func require(_ condition: Bool, _ reason: @autoclosure () -> String) throws(ModelLoadError) {
        guard condition else { throw .notGLTF(reason()) }
    }

    func requireIndex(_ index: Int?, below count: Int, _ what: @autoclosure () -> String) throws(ModelLoadError) {
        guard let index else { return }
        guard index >= 0, index < count else { throw .notGLTF("\(what()) \(index) out of range") }
    }

    func sum(_ a: Int, _ b: Int) throws(ModelLoadError) -> Int {
        let (result, overflow) = a.addingReportingOverflow(b)
        guard !overflow else { throw .notGLTF("arithmetic overflow") }
        return result
    }

    func product(_ a: Int, _ b: Int) throws(ModelLoadError) -> Int {
        let (result, overflow) = a.multipliedReportingOverflow(by: b)
        guard !overflow else { throw .notGLTF("arithmetic overflow") }
        return result
    }
}
