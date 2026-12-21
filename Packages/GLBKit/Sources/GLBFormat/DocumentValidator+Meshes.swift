import Foundation

/// Meshes, skins, the node forest, scenes, cameras and lights.
extension DocumentValidator {
    func stats(
        of mesh: GLTFDocument.Mesh, layouts: [AccessorLayout], maxValues: inout [Int: UInt32], primitives: inout Int
    ) throws(ModelLoadError) -> MeshStats {
        try require(!mesh.primitives.isEmpty, "mesh without primitives")
        var stats = MeshStats()
        stats.morphTargets = mesh.primitives[0].targets?.count ?? 0
        if let weights = mesh.weights {
            try require(weights.count == stats.morphTargets, "mesh.weights count")
        }
        for primitive in mesh.primitives {
            primitives += 1
            try require((primitive.targets?.count ?? 0) == stats.morphTargets, "primitives disagree on morph targets")
            try requireIndex(primitive.material, below: document.materials?.count ?? 0, "primitive.material")
            let vertexCount = try checkAttributes(of: primitive, layouts: layouts)
            stats.jointAccessors += primitive.attributes.filter { $0.key.hasPrefix("JOINTS_") }.map(\.value)

            var drawCount = vertexCount
            if let indices = primitive.indices {
                try requireIndex(indices, below: layouts.count, "primitive.indices")
                let layout = layouts[indices]
                try require(layout.element == .scalar && layout.component.isUnsignedInteger, "index accessor type")
                if let view = accessors[indices].bufferView {
                    // The converter reads indices tightly packed whatever the stride says.
                    try require(bufferViews[view].byteStride == nil, "index bufferView with byteStride")
                }
                let maximum = try cachedMax(of: indices, layouts: layouts, cache: &maxValues)
                try require(Int(maximum) < vertexCount, "index \(maximum) past \(vertexCount) vertices")
                drawCount = layout.count
            }
            let mode = primitive.mode ?? 4
            try require(isValidCount(drawCount, mode: mode), "\(drawCount) vertices for primitive mode \(mode)")
            if mode == 4 {
                try require(primitive.attributes["POSITION"] != nil, "triangle primitive without POSITION")
            }
            stats.triangles = try sum(stats.triangles, Self.triangles(drawCount, mode: mode))
            stats.vertices = try sum(stats.vertices, vertexCount)
            stats.vertexCost = try sum(stats.vertexCost, product(vertexCount, 1 + stats.morphTargets))
            try checkDraco(primitive, layouts: layouts)
            if primitive.extensions?.gaussianSplatting != nil {
                try checkSplatAttributes(primitive, layouts: layouts)
            }
        }
        return stats
    }

    /// All attribute and morph-target accessors of a primitive share one count; returns it.
    private func checkAttributes(
        of primitive: GLTFDocument.Primitive, layouts: [AccessorLayout]
    ) throws(ModelLoadError) -> Int {
        try require(!primitive.attributes.isEmpty, "primitive without attributes")
        var vertexCount: Int?
        let targetAccessors = (primitive.targets ?? []).flatMap(\.values)
        for accessor in Array(primitive.attributes.values) + targetAccessors {
            try requireIndex(accessor, below: layouts.count, "primitive attribute")
            let count = layouts[accessor].count
            try require(vertexCount == nil || vertexCount == count, "primitive attributes disagree on count")
            vertexCount = count
        }
        for (name, accessor) in primitive.attributes {
            let layout = layouts[accessor]
            if name.hasPrefix("JOINTS_") {
                try require(layout.element == .vec4 && (layout.component == .uint8 || layout.component == .uint16),
                            "\(name) type")
            } else if name.hasPrefix("WEIGHTS_") {
                try require(layout.element == .vec4 && [.float32, .uint8, .uint16].contains(layout.component),
                            "\(name) type")
            } else if name == "POSITION" {
                try require(layout.element == .vec3, "POSITION type")
            }
        }
        return vertexCount ?? 0
    }

    private func checkDraco(_ primitive: GLTFDocument.Primitive, layouts: [AccessorLayout]) throws(ModelLoadError) {
        guard let draco = primitive.extensions?.draco else { return }
        try requireIndex(draco.bufferView, below: bufferViews.count, "KHR_draco_mesh_compression.bufferView")
        guard bufferViews[draco.bufferView].byteLength <= limits.maxDecodedDracoBytes else {
            throw .overBudget("Draco data of \(bufferViews[draco.bufferView].byteLength) bytes")
        }
        var decodedBytes = 0
        for (name, id) in draco.attributes {
            try require(id >= 0, "Draco attribute id")
            guard let accessor = primitive.attributes[name] else { throw .notGLTF("Draco attribute \(name) not on the primitive") }
            decodedBytes = try sum(decodedBytes, product(layouts[accessor].count, layouts[accessor].elementSize))
        }
        if let indices = primitive.indices {
            decodedBytes = try sum(decodedBytes, product(layouts[indices].count, 4))
        }
        guard decodedBytes <= limits.maxDecodedDracoBytes else {
            throw .overBudget("Draco primitive decoding to \(decodedBytes) bytes")
        }
    }

    /// The converter's splat branch reads ROTATION as four floats and every other splat
    /// attribute as three or one per splat, and throws (then traps) when one is missing.
    private func checkSplatAttributes(_ primitive: GLTFDocument.Primitive, layouts: [AccessorLayout]) throws(ModelLoadError) {
        let prefix = "\(ExtensionName.gaussianSplatting):"
        let required: [String: ElementType] = ["POSITION": .vec3, prefix + "ROTATION": .vec4, prefix + "SCALE": .vec3,
                                               prefix + "OPACITY": .scalar, prefix + "SH_DEGREE_0_COEF_0": .vec3]
        for (name, element) in required {
            guard let accessor = primitive.attributes[name] else { throw .notGLTF("splat primitive without \(name)") }
            try require(layouts[accessor].element == element, "\(name) type")
        }
        for (name, accessor) in primitive.attributes where name.hasPrefix(prefix + "SH_DEGREE_") {
            try require(layouts[accessor].element == .vec3, "\(name) type")
        }
    }

    private func cachedMax(of accessor: Int, layouts: [AccessorLayout], cache: inout [Int: UInt32]) throws(ModelLoadError) -> UInt32 {
        if let known = cache[accessor] { return known }
        let maximum = try reader.maxUnsigned(layouts[accessor])
        cache[accessor] = maximum
        return maximum
    }

    /// glTF 2.0 §3.7.2.1: the number of vertex indices must suit the topology.
    private func isValidCount(_ count: Int, mode: Int) -> Bool {
        switch mode {
        case 0: count > 0
        case 1: count % 2 == 0
        case 2, 3: count >= 2
        case 4: count % 3 == 0
        case 5, 6: count >= 3
        default: false
        }
    }

    static func triangles(_ count: Int, mode: Int) -> Int {
        switch mode {
        case 4: count / 3
        case 5, 6: max(count - 2, 0)
        default: 0
        }
    }

    func checkSkins(layouts: [AccessorLayout]) throws(ModelLoadError) {
        for skin in document.skins ?? [] {
            try require(!skin.joints.isEmpty, "skin without joints")
            for joint in skin.joints { try requireIndex(joint, below: nodes.count, "skin joint") }
            try require(Set(skin.joints).count == skin.joints.count, "skin lists a joint twice")
            try requireIndex(skin.skeleton, below: nodes.count, "skin.skeleton")
            if let matrices = skin.inverseBindMatrices {
                try requireIndex(matrices, below: layouts.count, "skin.inverseBindMatrices")
                let layout = layouts[matrices]
                try require(layout.element == .mat4 && layout.component == .float32
                            && layout.count >= skin.joints.count, "inverseBindMatrices accessor")
            }
        }
    }

    /// Children in range, no node with two parents, no cycle, depth within the cap. Returns each
    /// node's parent.
    func checkNodeForest() throws(ModelLoadError) -> [Int?] {
        var parents = [Int?](repeating: nil, count: nodes.count)
        for (index, node) in nodes.enumerated() {
            for child in node.children ?? [] {
                try requireIndex(child, below: nodes.count, "node child")
                try require(parents[child] == nil && child != index, "node \(child) has two parents")
                parents[child] = index
            }
        }
        // Depth-first from the roots, iteratively: a deep chain must not exhaust the stack.
        var visited = 0
        var stack = nodes.indices.filter { parents[$0] == nil }.map { (node: $0, depth: 1) }
        while let (node, depth) = stack.popLast() {
            visited += 1
            guard depth <= limits.maxNodeDepth else { throw .overBudget("node hierarchy deeper than \(limits.maxNodeDepth)") }
            for child in nodes[node].children ?? [] { stack.append((child, depth + 1)) }
        }
        // With one parent each, nodes the roots cannot reach sit on a cycle.
        try require(visited == nodes.count, "node hierarchy has a cycle")
        return parents
    }

    func checkNodes(report: Report, maxValues: inout [Int: UInt32]) throws(ModelLoadError) {
        let skins = document.skins ?? []
        let lightCount = document.extensions?.lightsPunctual?.lights.count ?? 0
        for node in nodes {
            try requireIndex(node.mesh, below: report.meshes.count, "node.mesh")
            try requireIndex(node.skin, below: skins.count, "node.skin")
            try requireIndex(node.camera, below: document.cameras?.count ?? 0, "node.camera")
            try requireIndex(node.extensions?.lightsPunctual?.light, below: lightCount, "node light")
            try require(node.matrix.map { $0.count == 16 } ?? true, "node.matrix")
            try require(node.translation.map { $0.count == 3 } ?? true, "node.translation")
            try require(node.rotation.map { $0.count == 4 } ?? true, "node.rotation")
            try require(node.scale.map { $0.count == 3 } ?? true, "node.scale")
            guard let mesh = node.mesh else { continue }
            if let weights = node.weights {
                try require(weights.count == report.meshes[mesh].morphTargets, "node.weights count")
            }
            if let skin = node.skin {
                for accessor in report.meshes[mesh].jointAccessors {
                    let maximum = try cachedMax(of: accessor, layouts: report.layouts, cache: &maxValues)
                    try require(Int(maximum) < skins[skin].joints.count, "joint index \(maximum) past the skin")
                }
            }
        }
    }

    func checkScenes(parents: [Int?]) throws(ModelLoadError) {
        let scenes = document.scenes ?? []
        try requireIndex(document.scene, below: scenes.count, "scene")
        for scene in scenes {
            let roots = scene.nodes ?? []
            try require(Set(roots).count == roots.count, "scene lists a node twice")
            for root in roots {
                try requireIndex(root, below: nodes.count, "scene node")
                // A child listed as a root would be converted twice, with its whole subtree.
                try require(parents[root] == nil, "scene root \(root) has a parent")
            }
        }
    }

    func checkCameras() throws(ModelLoadError) {
        for camera in document.cameras ?? [] {
            switch camera.type {
            case "perspective":
                guard let p = camera.perspective else { throw .notGLTF("perspective camera without parameters") }
                try require(p.yfov > 0 && p.znear > 0 && (p.zfar.map { $0 > p.znear } ?? true)
                            && (p.aspectRatio.map { $0 > 0 } ?? true), "perspective camera parameters")
            case "orthographic":
                guard let o = camera.orthographic else { throw .notGLTF("orthographic camera without parameters") }
                try require(o.xmag != 0 && o.ymag != 0 && o.znear >= 0 && o.zfar > o.znear, "orthographic camera parameters")
            default:
                throw .notGLTF("camera.type")
            }
        }
    }

    func checkLights() throws(ModelLoadError) {
        for light in document.extensions?.lightsPunctual?.lights ?? [] {
            try require(["directional", "point", "spot"].contains(light.type), "light.type")
            try require(light.range.map { $0 > 0 } ?? true, "light.range")
        }
    }
}
