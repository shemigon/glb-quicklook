import Foundation
import GLBFormat
import Testing
@testable import GLBUI

@MainActor
@Suite struct PreviewPresentationTests {
    @Test func phasesMapToTheirSurfaces() {
        #expect(PreviewPresentation(.idle).content == .nothing)
        #expect(PreviewPresentation(.loading).content == .loading)
        #expect(PreviewPresentation(.failed(.unreadable)).content == .message(.unreadable))
        #expect(PreviewPresentation(.loaded(Fixtures.summary(), clipCount: 0)).content == .scene)
    }

    @Test func controlBarShowsOnlyWithTheScene() {
        #expect(PreviewPresentation(.loaded(Fixtures.summary(), clipCount: 0)).showsControlBar)
        #expect(!PreviewPresentation(.loading).showsControlBar)
        #expect(!PreviewPresentation(.failed(.unreadable)).showsControlBar)
        #expect(!PreviewPresentation(.idle).showsControlBar)
    }

    @Test func playbackControlsShowOnlyWithClips() {
        let summary = Fixtures.summary(animationNames: ["Walk"])
        #expect(PreviewPresentation(.loaded(summary, clipCount: 1)).showsPlaybackControls)
        #expect(!PreviewPresentation(.loaded(summary, clipCount: 0)).showsPlaybackControls)
        #expect(!PreviewPresentation(.loaded(Fixtures.summary(), clipCount: 0)).showsPlaybackControls)
    }

    @Test func approximateIndicatorShowsIfAndOnlyIfTheRenderIsApproximate() throws {
        let exact = PreviewPresentation(.loaded(Fixtures.summary(), clipCount: 0))
        #expect(exact.approximateRenderNotes == nil)

        let approximate = PreviewPresentation(.loaded(
            Fixtures.summary(renderNotes: [
                .extensionApproximated("KHR_materials_sheen"),
                .resourceMissing("wood.png"),
                .animationSkipped("Wave"),
            ]),
            clipCount: 0
        ))
        let notes = try #require(approximate.approximateRenderNotes)
        #expect(notes.count == 3)
        #expect(notes[0].contains("KHR_materials_sheen"))
        #expect(notes[1].contains("wood.png"))
        #expect(notes[2].contains("Wave"))
    }

    @Test func emptyGeometryShowsTheNoticeOverTheScene() {
        let empty = PreviewPresentation(.loaded(Fixtures.summary(vertexCount: 0), clipCount: 0))
        #expect(empty.content == .scene)
        #expect(empty.emptyGeometryNotice?.title == "This file has no visible geometry")

        #expect(PreviewPresentation(.loaded(Fixtures.summary(), clipCount: 0)).emptyGeometryNotice == nil)
    }

    @Test func everyFailureHasItsOwnMessage() {
        let titles = PreviewFailure.samples.map { PreviewMessage($0, recovery: nil).title }
        #expect(Set(titles).count == PreviewFailure.samples.count)
        #expect(titles.allSatisfy { !$0.isEmpty })
    }

    @Test func missingExtensionsAreNamed() {
        let message = PreviewMessage(.requiresExtension(["KHR_a", "EXT_b"]), recovery: nil)
        #expect(message.detail.contains("KHR_a"))
        #expect(message.detail.contains("EXT_b"))
    }

    @Test func needsFolderAccessOffersTheRecovery() {
        #expect(PreviewMessage(.needsFolderAccess, recovery: .chooseFolder).action == .chooseFolder)
    }

    @Test(arguments: PreviewFailure.samples.filter { $0 != .needsFolderAccess })
    func otherFailuresOfferNoRecovery(failure: PreviewFailure) {
        #expect(PreviewMessage(failure, recovery: .chooseFolder).action == nil)
    }

    @Test func needsFolderAccessWithoutARecoverySaysWhatToDo() {
        let message = PreviewMessage(.needsFolderAccess, recovery: nil)
        #expect(message.action == nil)
        #expect(message.detail.contains("Open With"))
    }

    @Test func wrongFolderKeepsTheButtonAndSaysWhichFolder() {
        let ready = PreviewMessage(.needsFolderAccess, recovery: .chooseFolder)
        let failed = PreviewMessage(.needsFolderAccess, recovery: .chooseFolder, recoveryFailed: true)
        #expect(failed.action == .chooseFolder)
        #expect(failed.detail != ready.detail)
    }

    @Test func accessibilitySummaryCountsWhatTheModelHolds() {
        let summary = ModelSummary(
            fileName: "Fox.glb", triangleCount: 1_200, materialCount: 1, animationNames: ["Walk", "Run"]
        )
        #expect(PreviewPresentation.accessibilitySummary(of: summary) == "1,200 triangles, 1 material, 2 animations")
    }
}
