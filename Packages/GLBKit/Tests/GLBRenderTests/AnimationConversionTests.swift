import Foundation
import GLBFormat
import RealityKit
import Testing
@testable import GLBRender

/// A triangle whose node is animated by one translation clip named "Clip".
private func animatedTriangle(times: [Float], translations: [Float], interpolation: String = "LINEAR") -> Data {
    var (glb, json) = TestGLB.indexedTriangle()
    let input = glb.addFloats(times, type: "SCALAR", minMax: true)
    let output = glb.addFloats(translations, type: "VEC3")
    json["animations"] = [[
        "name": "Clip",
        "samplers": [["input": input, "output": output, "interpolation": interpolation]],
        "channels": [["sampler": 0, "target": ["node": 0, "path": "translation"]]],
    ]]
    return glb.encoded(json)
}

@MainActor
@Suite struct AnimationConversionTests {
    @Test func validClipIsConverted() async throws {
        let data = animatedTriangle(times: [0, 1], translations: [0, 0, 0, 1, 0, 0])

        let model = try await ModelLoader.convertUnvalidated(data)

        #expect(model.summary.renderNotes.isEmpty)
        #expect(model.entity.availableAnimations.count == 1)
    }

    @Test(arguments: [
        // More values than key times: the upstream precondition trapped here.
        ("mismatched counts", [0, 1] as [Float], [Float](repeating: 0, count: 9), "LINEAR"),
        // Cubic with one value per key passed the upstream precondition, then read past the values.
        ("cubic, one value per key", [0, 1], [Float](repeating: 0, count: 6), "CUBICSPLINE"),
        ("decreasing key times", [1, 0], [Float](repeating: 0, count: 6), "LINEAR"),
        ("negative key time", [-1, 0], [Float](repeating: 0, count: 6), "LINEAR"),
        // 3e10 frames at 30 per second: refused before anything is allocated.
        ("1e9 seconds long", [0, 1e9], [Float](repeating: 0, count: 6), "LINEAR"),
    ])
    func malformedClipIsSkippedAndTheModelStillLoads(
        _ label: String, times: [Float], translations: [Float], interpolation: String
    ) async throws {
        let data = animatedTriangle(times: times, translations: translations, interpolation: interpolation)

        let model = try await ModelLoader.convertUnvalidated(data)

        #expect(model.summary.renderNotes == [.animationSkipped("Clip")], "\(label)")
        #expect(model.entity.availableAnimations.isEmpty, "\(label)")
        #expect(modelEntityCount(model.entity) == 1, "\(label)")
    }

    /// Clips are played by their index in `availableAnimations`, so a name list that still holds a
    /// skipped clip mislabels every clip after it.
    @Test func skippedClipLeavesTheStoredClipsNamedIndexForIndex() async throws {
        var (glb, json) = TestGLB.indexedTriangle()
        let times = glb.addFloats([0, 1], type: "SCALAR", minMax: true)
        let decreasingTimes = glb.addFloats([1, 0], type: "SCALAR", minMax: true)
        let output = glb.addFloats([0, 0, 0, 1, 0, 0], type: "VEC3")
        func clip(_ name: String?, input: Int) -> [String: Any] {
            var clip: [String: Any] = [
                "samplers": [["input": input, "output": output]],
                "channels": [["sampler": 0, "target": ["node": 0, "path": "translation"]]],
            ]
            clip["name"] = name
            return clip
        }
        json["animations"] = [clip("First", input: times), clip("Broken", input: decreasingTimes), clip(nil, input: times)]
        let data = glb.encoded(json)
        // As ValidatedGLTF names them; it does not see that "Broken" cannot be converted.
        let validated = ModelSummary(fileName: "test.glb", animationNames: ["First", "Broken", "Animation 3"])

        let model = try await ModelLoader.convert(limits: .preview) { () throws(ModelLoadError) -> ModelLoader.ValidatedBytes in
            ModelLoader.ValidatedBytes(data: data, summary: validated)
        }

        #expect(model.entity.availableAnimations.count == 2)
        #expect(model.summary.animationNames == ["First", "Animation 3"])
        #expect(model.summary.renderNotes == [.animationSkipped("Broken")])
    }
}
