import Foundation
import GLBFormat
import Testing
@testable import GLBUI

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PreviewSessionTests {
    let loader = ControlledLoader()

    func makeSession() -> PreviewSession {
        PreviewSession(model: PreviewModel(load: loader.load, prefersReducedMotion: { true }))
    }

    @Test func aNewFileCancelsThePendingLoad() async throws {
        let session = makeSession()
        session.load(Fixtures.url)
        let firstCall = try await loader.nextCall()
        let firstLoad = try #require(session.currentLoad)

        let otherURL = URL(fileURLWithPath: "/Models/Other.glb")
        session.load(otherURL)
        let secondCall = try await loader.nextCall()
        #expect(firstLoad.isCancelled)
        #expect(secondCall.url == otherURL)

        let secondLoad = try #require(session.currentLoad)
        secondCall.fail(.unreadable)
        await secondLoad.finish()
        firstCall.succeed(try Fixtures.model())
        await firstLoad.finish()
        #expect(session.model.presentationState == .failed(.unreadable))
    }

    @Test func cancelStopsAPendingLoadAndResumeRestartsIt() async throws {
        let session = makeSession()
        let folder = URL(fileURLWithPath: "/Models")
        session.load(Fixtures.url, folderAccess: folder)
        let firstCall = try await loader.nextCall()
        let firstLoad = try #require(session.currentLoad)

        session.cancel()
        #expect(firstLoad.isCancelled)
        #expect(session.currentLoad == nil)
        firstCall.succeed(try Fixtures.model())
        await firstLoad.finish()
        #expect(session.model.presentationState == .idle)

        session.resume()
        let again = try await loader.nextCall()
        #expect(again.url == Fixtures.url)
        #expect(again.folderAccess == folder)
        again.fail(.unreadable)
        await session.currentLoad?.finish()
    }

    @Test func cancelAndResumeAfterAFinishedLoadLeaveItShown() async throws {
        let session = makeSession()
        session.load(Fixtures.url)
        let load = try #require(session.currentLoad)
        try await loader.nextCall().fail(.unreadable)
        await load.finish()

        session.cancel()
        session.resume()
        #expect(session.currentLoad == nil)
        #expect(session.model.presentationState == .failed(.unreadable))
    }
}
