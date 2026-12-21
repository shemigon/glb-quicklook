import RealityKit
import Testing
@testable import GLBUI

@MainActor
@Suite struct PlaybackControllerTests {
    @Test func boxWithoutAnimationsHasNoClipsAndPlayDoesNothing() {
        let playback = PlaybackController(
            entity: ModelEntity(mesh: .generateBox(size: 1)), clipNames: ["Ghost"], autoplay: true
        )
        #expect(playback.clips.isEmpty)
        #expect(playback.selectedClip == nil)
        #expect(!playback.isPlaying)

        playback.play()
        playback.toggle()
        playback.seek(toFraction: 0.5)
        #expect(!playback.isPlaying)
        #expect(playback.currentFraction == 0)
        #expect(playback.duration == 0)
    }

    @Test func clipsAreNamedByIndexWithAFallbackForMissingNames() throws {
        let playback = try makePlayback(clipSeconds: [1, 1, 1], clipNames: ["Walk", ""])
        #expect(playback.clips.map(\.name) == ["Walk", "Animation 2", "Animation 3"])
        #expect(playback.clips.map(\.id) == [0, 1, 2])
    }

    @Test func autoplayStartsTheFirstClip() throws {
        let playback = try makePlayback(clipSeconds: [2, 4], autoplay: true)
        #expect(playback.selectedClip == playback.clips.first)
        #expect(playback.isPlaying)
        #expect(playback.duration == 2)
    }

    @Test func withoutAutoplayTheFirstClipIsSelectedButPaused() throws {
        let playback = try makePlayback(clipSeconds: [2], autoplay: false)
        #expect(playback.selectedClip == playback.clips.first)
        #expect(!playback.isPlaying)
    }

    @Test func playPauseAndToggleFlipThePlayState() throws {
        let playback = try makePlayback(clipSeconds: [2], autoplay: false)
        playback.play()
        #expect(playback.isPlaying)
        playback.pause()
        #expect(!playback.isPlaying)
        playback.toggle()
        #expect(playback.isPlaying)
    }

    @Test func selectingAClipSwitchesDurationAndKeepsThePlayState() throws {
        let playback = try makePlayback(clipSeconds: [2, 4], autoplay: false)
        playback.select(playback.clips[1])
        #expect(playback.selectedClip == playback.clips[1])
        #expect(playback.duration == 4)
        #expect(!playback.isPlaying)
    }

    @Test func aRebuiltSceneResumesThePausedClipWhereItWas() throws {
        let entity = ModelEntity(mesh: .generateBox(size: 1))
        let playback = try makePlayback(clipSeconds: [2], entity: entity)
        playback.seek(toFraction: 0.5)
        try #require(abs(playback.currentFraction - 0.5) < 0.01, "the harness has no live controller")

        playback.holdPosition()  // as Reset View does
        entity.stopAllAnimations()  // as leaving the old scene does
        try #require(playback.currentFraction == 0, "stopping didn't reset the position")
        playback.restartIfStopped()

        #expect(abs(playback.currentFraction - 0.5) < 0.01)
        #expect(!playback.isPlaying)
    }

    @Test func aPositionHeldBeforeSwitchingClipsIsNotCarriedToTheNewClip() throws {
        let entity = ModelEntity(mesh: .generateBox(size: 1))
        let playback = try makePlayback(clipSeconds: [2, 4], entity: entity)
        playback.seek(toFraction: 0.5)
        try #require(abs(playback.currentFraction - 0.5) < 0.01, "the harness has no live controller")
        playback.holdPosition()
        playback.select(playback.clips[1])

        entity.stopAllAnimations()
        try #require(playback.currentFraction == 0, "stopping didn't reset the position")
        playback.restartIfStopped()

        #expect(playback.selectedClip == playback.clips[1])
        #expect(playback.currentFraction < 0.01)
    }

    private func makePlayback(
        clipSeconds: [Double], clipNames: [String] = [], autoplay: Bool = false,
        entity: Entity = ModelEntity(mesh: .generateBox(size: 1))
    ) throws -> PlaybackController {
        PlaybackController(
            entity: entity, animations: try Fixtures.animations(clipSeconds),
            clipNames: clipNames, autoplay: autoplay
        )
    }
}
