import Foundation

/// Animation structure, and what resampling each animation costs the converter.
extension DocumentValidator {
    private static let transformPaths: Set = ["translation", "rotation", "scale"]
    /// The converter resamples at no less than 30 keys per second (`maximumSampleInterval`).
    private static let minimumSampleInterval = 1.0 / 30

    /// Checks every channel and sampler; returns each input accessor's time range.
    func checkAnimations(
        layouts: [AccessorLayout], meshes: [MeshStats]
    ) throws(ModelLoadError) -> [Int: ClosedRange<Float>] {
        var inputRanges: [Int: ClosedRange<Float>] = [:]
        for animation in document.animations ?? [] {
            try require(!animation.channels.isEmpty && !animation.samplers.isEmpty, "empty animation")
            for sampler in animation.samplers {
                try requireIndex(sampler.input, below: layouts.count, "animation sampler input")
                try requireIndex(sampler.output, below: layouts.count, "animation sampler output")
                let interpolation = sampler.interpolation ?? "LINEAR"
                try require(["LINEAR", "STEP", "CUBICSPLINE"].contains(interpolation), "animation interpolation")
                let input = layouts[sampler.input]
                try require(interpolation != "CUBICSPLINE" || input.count >= 2, "cubic sampler with one key")
                if inputRanges[sampler.input] == nil {
                    guard let range = try reader.floatRange(input) else { throw .notGLTF("animation time not finite") }
                    inputRanges[sampler.input] = range
                }
            }
            for channel in animation.channels {
                try requireIndex(channel.sampler, below: animation.samplers.count, "channel.sampler")
                try requireIndex(channel.target.node, below: nodes.count, "channel target node")
                guard let node = channel.target.node else { continue }
                let morphTargets = nodes[node].mesh.map { meshes[$0].morphTargets } ?? 0
                try checkOutput(of: animation.samplers[channel.sampler], path: channel.target.path,
                                morphTargets: morphTargets, layouts: layouts)
            }
        }
        return inputRanges
    }

    /// GLTFKit2's transform sampler traps unless a vector output has exactly one value per key
    /// (three for CUBICSPLINE), so the output's type and count are pinned to the input's.
    private func checkOutput(
        of sampler: GLTFDocument.AnimationSampler, path: String, morphTargets: Int, layouts: [AccessorLayout]
    ) throws(ModelLoadError) {
        let input = layouts[sampler.input]
        let output = layouts[sampler.output]
        let valuesPerKey = sampler.interpolation == "CUBICSPLINE" ? 3 : 1
        let expected = try product(input.count, valuesPerKey)
        switch path {
        case "translation", "scale":
            try require(output.element == .vec3 && output.count == expected, "\(path) output")
        case "rotation":
            try require(output.element == .vec4 && output.count == expected, "rotation output")
        case "weights":
            try require(output.element == .scalar, "weights output type")
            if morphTargets > 0 {
                try require(output.count == (try product(expected, morphTargets)), "weights output count")
            } else {
                try require(output.count % expected == 0, "weights output count")
            }
        default:
            throw .notGLTF("animation path \(path)")
        }
    }

    /// Keys the converter will generate for `animation`, following `GLTFTransformSampler` and
    /// `weightAnimation`: one track per animated node at the finer of its own key spacing and
    /// 1/30 s; joints share one timeline from `min(0, start)` at the finest joint spacing, and
    /// that timeline is copied once more per skinned mesh. Every channel's keys and values are
    /// also read in full, whatever the duration: a zero-length track still costs its keys.
    func sampleCost(of animation: GLTFDocument.Animation, inputRanges: [Int: ClosedRange<Float>],
                    layouts: [AccessorLayout], meshes: [MeshStats]) -> Double {
        struct Track { var start = Double.infinity, end = -Double.infinity, keys = 1 }
        var tracks: [Int: Track] = [:]
        var cost = 0.0
        for channel in animation.channels {
            guard let node = channel.target.node else { continue }
            let sampler = animation.samplers[channel.sampler]
            let keys = layouts[sampler.input].count
            cost += Double(keys) + Double(layouts[sampler.output].count)
            guard let range = inputRanges[sampler.input] else { continue }
            let duration = Double(range.upperBound) - Double(range.lowerBound)
            if Self.transformPaths.contains(channel.target.path) {
                var track = tracks[node] ?? Track()
                track.start = min(track.start, Double(range.lowerBound))
                track.end = max(track.end, Double(range.upperBound))
                track.keys = max(track.keys, keys)
                tracks[node] = track
            } else if channel.target.path == "weights" {
                let names = nodes[node].mesh.map { meshes[$0].morphTargets } ?? 0
                cost += (max(Double(keys - 1), (duration * 30).rounded(.up)) + 1) * Double(names)
            }
        }
        let skins = document.skins ?? []
        let joints = Set(skins.flatMap(\.joints))
        var jointStart = 0.0, jointEnd = 0.0, jointInterval = Self.minimumSampleInterval, jointTracks = 0
        for (node, track) in tracks {
            let duration = track.end - track.start
            let interval = duration > 0 ? min(duration / Double(track.keys), Self.minimumSampleInterval)
                                        : Self.minimumSampleInterval
            if joints.contains(node) {
                jointStart = min(jointStart, track.start)
                jointEnd = max(jointEnd, track.end)
                jointInterval = min(jointInterval, interval)
                jointTracks += 1
            } else {
                cost += (duration / interval).rounded(.down) + 1
            }
        }
        if jointTracks > 0 {
            let boundJoints = nodes.reduce(0) { total, node in
                guard node.mesh != nil, let skin = node.skin else { return total }
                return total + skins[skin].joints.count
            }
            let frames = ((jointEnd - jointStart) / jointInterval).rounded(.down) + 1
            cost += frames * Double(jointTracks + boundJoints)
        }
        return cost
    }
}
