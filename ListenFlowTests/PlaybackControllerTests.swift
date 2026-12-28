import XCTest
@testable import ListenFlow

@MainActor
private final class TestClock {
    var now: Date

    init(_ now: Date) {
        self.now = now
    }

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

@MainActor
final class PlaybackControllerTests: XCTestCase {
    private var clockStart: Date {
        Date(timeIntervalSince1970: 1_000_000)
    }

    private var futureExpiry: Date {
        Date(timeIntervalSince1970: 4_000_000_000)
    }

    func testLoadReadyAndPlayTransitions() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        let presentation = makePresentation(duration: 120)

        controller.load(presentation)
        XCTAssertEqual(controller.snapshot.itemID, presentation.id)
        XCTAssertEqual(controller.snapshot.phase, .loading)
        XCTAssertEqual(controller.snapshot.title, presentation.title)
        XCTAssertEqual(service.loadCalls.count, 1)
        XCTAssertEqual(service.loadCalls[0].url, presentation.stream.playbackURL)
        let token = loadToken(service, at: 0)

        service.emit(.ready(token: token, duration: 120))
        XCTAssertEqual(controller.snapshot.phase, .buffering)
        XCTAssertEqual(controller.snapshot.duration, 120)
        XCTAssertEqual(service.playCalls.last?.token, token)
        XCTAssertEqual(service.playCalls.last?.rate, 1.0)

        service.emit(.timeControlStatusChanged(token: token, status: .waitingToPlay))
        XCTAssertEqual(controller.snapshot.phase, .buffering)

        service.emit(.timeControlStatusChanged(token: token, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)

        service.emit(.timeUpdated(token: token, time: 30))
        XCTAssertEqual(controller.snapshot.currentTime, 30)
        XCTAssertEqual(controller.snapshot.rate, 1.0)
        XCTAssertTrue(controller.snapshot.supportsSeeking)
    }

    func testPauseAndBufferingAreNotTreatedAsEnded() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        controller.load(makePresentation(duration: 100))
        let token = loadToken(service, at: 0)
        service.emit(.ready(token: token, duration: 100))
        service.emit(.timeControlStatusChanged(token: token, status: .playing))
        service.emit(.timeUpdated(token: token, time: 25))

        controller.pause()
        XCTAssertEqual(controller.snapshot.phase, .paused)
        XCTAssertEqual(service.pauseCalls.last, token)
        service.emit(.timeControlStatusChanged(token: token, status: .paused))
        service.emit(.bufferingChanged(token: token, isBuffering: true))
        XCTAssertEqual(controller.snapshot.phase, .paused)
        XCTAssertNotEqual(controller.snapshot.phase, .ended)

        controller.play()
        XCTAssertEqual(controller.snapshot.phase, .buffering)
        service.emit(.timeControlStatusChanged(token: token, status: .waitingToPlay))
        XCTAssertEqual(controller.snapshot.phase, .buffering)
        service.emit(.timeControlStatusChanged(token: token, status: .paused))
        XCTAssertNotEqual(controller.snapshot.phase, .ended)
        XCTAssertEqual(controller.snapshot.phase, .buffering)

        service.emit(.bufferingChanged(token: token, isBuffering: false))
        service.emit(.timeControlStatusChanged(token: token, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)

        service.emit(.timeControlStatusChanged(token: token, status: .paused))
        XCTAssertNotEqual(controller.snapshot.phase, .ended)
        XCTAssertEqual(controller.snapshot.phase, .buffering)
    }

    func testEndedPlaybackReplaysFromStartOnPlay() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        controller.load(makePresentation(duration: 100))
        let token = loadToken(service, at: 0)
        service.emit(.ready(token: token, duration: 100))
        service.emit(.timeControlStatusChanged(token: token, status: .playing))
        service.emit(.timeUpdated(token: token, time: 80))
        service.emit(.ended(token: token))

        XCTAssertEqual(controller.snapshot.phase, .ended)
        XCTAssertEqual(controller.snapshot.currentTime, 100)

        let seekCountBefore = service.seekCalls.count
        controller.play()
        XCTAssertEqual(service.seekCalls.count, seekCountBefore + 1)
        XCTAssertEqual(service.seekCalls.last?.token, token)
        XCTAssertEqual(service.seekCalls.last?.time, 0)
        XCTAssertEqual(service.playCalls.last?.token, token)
        XCTAssertNotEqual(controller.snapshot.phase, .ended)

        service.emit(.timeControlStatusChanged(token: token, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)
    }

    func testSeekClampingAndIgnoredBeforeReady() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        controller.load(makePresentation(duration: 100, supportsSeeking: true))
        let token = loadToken(service, at: 0)

        controller.seek(to: 50)
        XCTAssertTrue(service.seekCalls.isEmpty)
        XCTAssertEqual(controller.snapshot.currentTime, 0)

        service.emit(.ready(token: token, duration: 100))
        controller.seek(to: -10)
        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertEqual(service.seekCalls.last?.time, 0)

        controller.seek(to: 40)
        XCTAssertEqual(controller.snapshot.currentTime, 40)
        XCTAssertEqual(service.seekCalls.last?.time, 40)

        controller.seek(to: 200)
        XCTAssertEqual(controller.snapshot.currentTime, 100)
        XCTAssertEqual(service.seekCalls.last?.time, 100)

        controller.seek(by: -15)
        XCTAssertEqual(controller.snapshot.currentTime, 85)
        XCTAssertEqual(service.seekCalls.last?.time, 85)

        controller.seek(by: 50)
        XCTAssertEqual(controller.snapshot.currentTime, 100)
        XCTAssertEqual(service.seekCalls.last?.time, 100)
    }

    func testNonSeekableStreamIgnoresSeek() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        controller.load(makePresentation(duration: 100, supportsSeeking: false))
        let token = loadToken(service, at: 0)
        service.emit(.ready(token: token, duration: 100))

        controller.seek(to: 40)
        controller.seek(by: 15)

        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertTrue(service.seekCalls.isEmpty)
        XCTAssertFalse(controller.snapshot.supportsSeeking)
    }

    func testSeekIgnoredWhenDurationUnknown() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        controller.load(makePresentation(duration: nil, supportsSeeking: true))
        let token = loadToken(service, at: 0)
        service.emit(.ready(token: token, duration: nil))

        controller.seek(to: 30)
        controller.seek(by: 15)

        XCTAssertNil(controller.snapshot.duration)
        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertTrue(service.seekCalls.isEmpty)
    }

    func testRateClampingAndDeferredApplicationWhilePaused() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        controller.load(makePresentation(duration: 100))
        let token = loadToken(service, at: 0)
        service.emit(.ready(token: token, duration: 100))
        service.emit(.timeControlStatusChanged(token: token, status: .playing))

        controller.setRate(0.1)
        XCTAssertEqual(controller.snapshot.rate, 0.5)
        controller.setRate(5.0)
        XCTAssertEqual(controller.snapshot.rate, 2.0)
        controller.setRate(1.25)
        XCTAssertEqual(controller.snapshot.rate, 1.25)
        XCTAssertEqual(service.rateCalls.count, 3)
        XCTAssertEqual(service.rateCalls.last?.rate, 1.25)

        controller.pause()
        let rateCallsBeforePause = service.rateCalls.count
        controller.setRate(1.5)
        XCTAssertEqual(controller.snapshot.rate, 1.5)
        XCTAssertEqual(service.rateCalls.count, rateCallsBeforePause)

        controller.play()
        XCTAssertEqual(service.playCalls.last?.token, token)
        XCTAssertEqual(service.playCalls.last?.rate, 1.5)
    }

    func testInvalidAndLiveStreamsFailWithoutLoadingService() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )

        controller.load(makePresentation(isLive: true))
        XCTAssertEqual(
            controller.snapshot.phase,
            .failed(.resolver(.liveContentUnsupported))
        )
        XCTAssertTrue(service.loadCalls.isEmpty)

        controller.load(
            makePresentation(
                playbackURL: URL(string: "http://example.invalid/stream/fixture")
            )
        )
        XCTAssertEqual(controller.snapshot.phase, .failed(.service(.invalidURL)))
        XCTAssertTrue(service.loadCalls.isEmpty)
    }

    func testServiceFailureBeforeExpiryIsTerminal() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        controller.load(makePresentation(duration: 100))
        let token = loadToken(service, at: 0)
        service.emit(.ready(token: token, duration: 100))
        service.emit(.failed(token: token, error: .itemFailed))

        XCTAssertEqual(controller.snapshot.phase, .failed(.service(.itemFailed)))
        XCTAssertTrue(
            service.stopCalls.contains(InMemoryPlaybackService.StopCall(token: token))
        )
    }

    func testStaleServiceEventsAreIgnored() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        controller.load(makePresentation(duration: 100))
        let token = loadToken(service, at: 0)
        let stale = UUID()

        service.emit(.ready(token: stale, duration: 50))
        service.emit(.timeControlStatusChanged(token: stale, status: .playing))
        service.emit(.ended(token: stale))
        service.emit(.failed(token: stale, error: .itemFailed))
        service.emit(.timeUpdated(token: stale, time: 20))

        XCTAssertEqual(controller.snapshot.phase, .loading)
        XCTAssertEqual(controller.snapshot.duration, 100)
        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertTrue(service.playCalls.isEmpty)

        service.emit(.ready(token: token, duration: 100))
        service.emit(.timeControlStatusChanged(token: token, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)
    }

    func testInitialExpiredStreamRefreshesAndStartsPlayback() async {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let freshURL = URL(string: "https://example.invalid/stream/fresh")!
        let freshStream = ResolvedStream(
            playbackURL: freshURL,
            expiresAt: futureExpiry,
            isLive: false,
            supportsSeeking: true
        )
        let resolver = ScriptedStreamResolver(steps: [.stream(freshStream)])
        let controller = makeController(
            resolver: resolver,
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(
                duration: 100,
                expiresAt: Date(timeIntervalSince1970: 999_999)
            )
        )
        XCTAssertTrue(service.loadCalls.isEmpty)
        XCTAssertEqual(controller.snapshot.phase, .loading)

        await waitUntil {
            service.loadCalls.count == 1
        }
        let resolverCount = await resolver.callCount
        XCTAssertEqual(resolverCount, 1)
        let token = loadToken(service, at: 0)
        XCTAssertEqual(service.loadCalls[0].url, freshURL)
        XCTAssertEqual(controller.snapshot.refreshAttempts, 1)

        service.emit(.ready(token: token, duration: 100))
        XCTAssertEqual(controller.snapshot.phase, .buffering)
        XCTAssertEqual(service.playCalls.last?.token, token)
        XCTAssertEqual(service.playCalls.last?.rate, 1.0)

        service.emit(.timeControlStatusChanged(token: token, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)
        XCTAssertEqual(controller.snapshot.refreshAttempts, 0)
    }

    func testExpiredRefreshStopsAtMaxAttempts() async {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let expiredAgain = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/expired-again")!,
            expiresAt: Date(timeIntervalSince1970: 999_999),
            isLive: false,
            supportsSeeking: true
        )
        let resolver = ScriptedStreamResolver(
            steps: [
                .stream(expiredAgain),
                .failure(.expiredStream),
                .stream(SimulationFixtures.seekableStream)
            ]
        )
        let controller = makeController(
            resolver: resolver,
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(expiresAt: Date(timeIntervalSince1970: 999_999))
        )

        await waitUntil {
            if case .failed(.refreshLimitReached) = controller.snapshot.phase {
                return true
            }
            return false
        }

        XCTAssertEqual(
            controller.snapshot.phase,
            .failed(PlaybackFailure.refreshLimitReached)
        )
        let count = await resolver.callCount
        XCTAssertEqual(count, PlaybackController.maxRefreshAttempts)
        XCTAssertEqual(count, 2)
        XCTAssertTrue(service.loadCalls.isEmpty)

        controller.play()
        await Task.yield()
        let countAfterPlay = await resolver.callCount
        XCTAssertEqual(countAfterPlay, 2)
        XCTAssertEqual(
            controller.snapshot.phase,
            .failed(PlaybackFailure.refreshLimitReached)
        )
    }

    func testRefreshResolverErrorsMapToFailure() async {
        let restrictedClock = TestClock(clockStart)
        let restrictedService = InMemoryPlaybackService()
        let restrictedResolver = ScriptedStreamResolver(
            steps: [.failure(.restrictedContent)]
        )
        let restrictedController = makeController(
            resolver: restrictedResolver,
            service: restrictedService,
            clock: restrictedClock
        )
        restrictedController.load(
            makePresentation(expiresAt: Date(timeIntervalSince1970: 999_999))
        )
        await waitUntil {
            if case .failed = restrictedController.snapshot.phase {
                return true
            }
            return false
        }
        XCTAssertEqual(
            restrictedController.snapshot.phase,
            .failed(.resolver(.restrictedContent))
        )
        let restrictedCount = await restrictedResolver.callCount
        XCTAssertEqual(restrictedCount, 1)
        XCTAssertTrue(restrictedService.loadCalls.isEmpty)

        let cancelledClock = TestClock(clockStart)
        let cancelledService = InMemoryPlaybackService()
        let cancelledResolver = ScriptedStreamResolver(
            steps: [.failure(.cancelled)]
        )
        let cancelledController = makeController(
            resolver: cancelledResolver,
            service: cancelledService,
            clock: cancelledClock
        )
        cancelledController.load(
            makePresentation(expiresAt: Date(timeIntervalSince1970: 999_999))
        )
        await waitUntil {
            if case .failed = cancelledController.snapshot.phase {
                return true
            }
            return false
        }
        XCTAssertEqual(
            cancelledController.snapshot.phase,
            .failed(PlaybackFailure.cancelled)
        )
        let cancelledCount = await cancelledResolver.callCount
        XCTAssertEqual(cancelledCount, 1)
        XCTAssertTrue(cancelledService.loadCalls.isEmpty)
    }

    func testMidPlaybackExpiryRefreshesPreservingTimeRateAndIntent() async {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let freshURL = URL(string: "https://example.invalid/stream/refreshed")!
        let freshStream = ResolvedStream(
            playbackURL: freshURL,
            expiresAt: futureExpiry,
            isLive: false,
            supportsSeeking: true
        )
        let resolver = ScriptedStreamResolver(steps: [.stream(freshStream)])
        let controller = makeController(
            resolver: resolver,
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(
                duration: 100,
                expiresAt: clockStart.addingTimeInterval(5)
            )
        )
        let firstToken = loadToken(service, at: 0)
        service.emit(.ready(token: firstToken, duration: 100))
        service.emit(.timeControlStatusChanged(token: firstToken, status: .playing))
        service.emit(.timeUpdated(token: firstToken, time: 30))
        controller.setRate(1.5)
        XCTAssertEqual(controller.snapshot.rate, 1.5)
        XCTAssertEqual(service.rateCalls.last?.rate, 1.5)

        clock.advance(by: 10)
        service.emit(.timeUpdated(token: firstToken, time: 31))

        XCTAssertTrue(
            service.stopCalls.contains(InMemoryPlaybackService.StopCall(token: firstToken))
        )
        await waitUntil {
            service.loadCalls.count == 2
        }
        let secondToken = loadToken(service, at: 1)
        XCTAssertNotEqual(secondToken, firstToken)
        XCTAssertEqual(service.loadCalls[1].url, freshURL)
        XCTAssertEqual(controller.snapshot.currentTime, 31)
        XCTAssertEqual(controller.snapshot.phase, .loading)

        service.emit(.ready(token: secondToken, duration: 100))
        XCTAssertEqual(service.seekCalls.last?.token, secondToken)
        XCTAssertEqual(service.seekCalls.last?.time, 31)
        XCTAssertEqual(service.playCalls.last?.token, secondToken)
        XCTAssertEqual(service.playCalls.last?.rate, 1.5)
        XCTAssertEqual(controller.snapshot.currentTime, 31)
        XCTAssertEqual(controller.snapshot.phase, .buffering)

        service.emit(.timeControlStatusChanged(token: secondToken, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)
        XCTAssertEqual(controller.snapshot.refreshAttempts, 0)
    }

    func testRefreshWithNonSeekableStreamStartsAtZero() async {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let freshURL = URL(string: "https://example.invalid/stream/non-seekable")!
        let freshStream = ResolvedStream(
            playbackURL: freshURL,
            expiresAt: futureExpiry,
            isLive: false,
            supportsSeeking: false
        )
        let resolver = ScriptedStreamResolver(steps: [.stream(freshStream)])
        let controller = makeController(
            resolver: resolver,
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(
                duration: 100,
                expiresAt: clockStart.addingTimeInterval(5)
            )
        )
        let firstToken = loadToken(service, at: 0)
        service.emit(.ready(token: firstToken, duration: 100))
        service.emit(.timeControlStatusChanged(token: firstToken, status: .playing))
        service.emit(.timeUpdated(token: firstToken, time: 40))

        clock.advance(by: 10)
        service.emit(.timeUpdated(token: firstToken, time: 41))
        await waitUntil {
            service.loadCalls.count == 2
        }
        let secondToken = loadToken(service, at: 1)
        XCTAssertEqual(controller.snapshot.currentTime, 41)

        service.emit(.ready(token: secondToken, duration: 100))
        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertTrue(service.seekCalls.isEmpty)
        XCTAssertFalse(controller.snapshot.supportsSeeking)
        XCTAssertEqual(service.playCalls.last?.token, secondToken)
        XCTAssertEqual(service.playCalls.last?.rate, 1.0)
    }

    func testPauseDuringRefreshKeepsPausedWhenNewStreamBecomesReady() async {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let freshURL = URL(string: "https://example.invalid/stream/fresh")!
        let freshStream = ResolvedStream(
            playbackURL: freshURL,
            expiresAt: futureExpiry,
            isLive: false,
            supportsSeeking: true
        )
        let resolver = ScriptedStreamResolver(
            steps: [.stream(freshStream)],
            requiresManualRelease: true
        )
        let controller = makeController(
            resolver: resolver,
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(
                duration: 100,
                expiresAt: clockStart.addingTimeInterval(5)
            )
        )
        let firstToken = loadToken(service, at: 0)
        service.emit(.ready(token: firstToken, duration: 100))
        service.emit(.timeControlStatusChanged(token: firstToken, status: .playing))
        service.emit(.timeUpdated(token: firstToken, time: 25))

        clock.advance(by: 10)
        service.emit(.timeUpdated(token: firstToken, time: 26))
        await resolver.waitForCallCount(1)
        XCTAssertEqual(controller.snapshot.phase, .loading)

        controller.pause()
        XCTAssertEqual(controller.snapshot.phase, .loading)
        await resolver.releaseNext()

        await waitUntil {
            service.loadCalls.count == 2
        }
        let secondToken = loadToken(service, at: 1)
        let playCountBeforeReady = service.playCalls.count
        service.emit(.ready(token: secondToken, duration: 100))

        XCTAssertEqual(controller.snapshot.phase, .paused)
        XCTAssertEqual(service.seekCalls.last?.token, secondToken)
        XCTAssertEqual(service.seekCalls.last?.time, 26)
        XCTAssertEqual(service.playCalls.count, playCountBeforeReady)

        controller.play()
        XCTAssertEqual(service.playCalls.last?.token, secondToken)
        XCTAssertEqual(controller.snapshot.phase, .buffering)

        service.emit(.timeControlStatusChanged(token: secondToken, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)
    }

    func testSwitchingItemIgnoresLateRefreshResultAndOldTokenEvents() async {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let lateStream = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/old-refresh")!,
            expiresAt: futureExpiry,
            isLive: false,
            supportsSeeking: true
        )
        let resolver = ScriptedStreamResolver(
            steps: [.stream(lateStream)],
            requiresManualRelease: true
        )
        let controller = makeController(
            resolver: resolver,
            service: service,
            clock: clock
        )
        let oldPresentation = makePresentation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000201")!,
            sourceID: "old-item",
            duration: 100,
            expiresAt: clockStart.addingTimeInterval(5)
        )
        controller.load(oldPresentation)
        let oldToken = loadToken(service, at: 0)
        service.emit(.ready(token: oldToken, duration: 100))
        service.emit(.timeControlStatusChanged(token: oldToken, status: .playing))
        service.emit(.timeUpdated(token: oldToken, time: 20))

        clock.advance(by: 10)
        service.emit(.timeUpdated(token: oldToken, time: 21))
        await resolver.waitForCallCount(1)

        let newURL = URL(string: "https://example.invalid/stream/new-item")!
        let newPresentation = makePresentation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000202")!,
            sourceID: "new-item",
            duration: 200,
            playbackURL: newURL,
            expiresAt: futureExpiry
        )
        controller.load(newPresentation)
        XCTAssertEqual(service.loadCalls.count, 2)
        let newToken = loadToken(service, at: 1)
        XCTAssertEqual(service.loadCalls[1].url, newURL)
        XCTAssertEqual(controller.snapshot.itemID, newPresentation.id)
        XCTAssertEqual(controller.snapshot.phase, .loading)

        await resolver.releaseNext()
        await Task.yield()
        try? await Task.sleep(nanoseconds: 5_000_000)

        XCTAssertEqual(service.loadCalls.count, 2)
        XCTAssertEqual(controller.snapshot.itemID, newPresentation.id)
        XCTAssertEqual(controller.snapshot.phase, .loading)

        service.emit(.ready(token: oldToken, duration: 500))
        service.emit(.timeControlStatusChanged(token: oldToken, status: .playing))
        service.emit(.ended(token: oldToken))
        service.emit(.failed(token: oldToken, error: .itemFailed))
        XCTAssertEqual(controller.snapshot.itemID, newPresentation.id)
        XCTAssertEqual(controller.snapshot.phase, .loading)

        service.emit(.ready(token: newToken, duration: 200))
        service.emit(.timeControlStatusChanged(token: newToken, status: .playing))
        XCTAssertEqual(controller.snapshot.itemID, newPresentation.id)
        XCTAssertEqual(controller.snapshot.phase, .playing)
        XCTAssertEqual(controller.snapshot.duration, 200)
        XCTAssertEqual(service.playCalls.last?.token, newToken)
    }

    func testStopCancelsRefreshAndIgnoresLateResult() async {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let freshStream = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/fresh")!,
            expiresAt: futureExpiry,
            isLive: false,
            supportsSeeking: true
        )
        let resolver = ScriptedStreamResolver(
            steps: [.stream(freshStream)],
            requiresManualRelease: true
        )
        let controller = makeController(
            resolver: resolver,
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(expiresAt: Date(timeIntervalSince1970: 999_999))
        )
        await resolver.waitForCallCount(1)
        controller.stop()
        XCTAssertEqual(controller.snapshot, .idle)

        await resolver.releaseNext()
        await Task.yield()
        try? await Task.sleep(nanoseconds: 5_000_000)

        XCTAssertTrue(service.loadCalls.isEmpty)
        let count = await resolver.callCount
        XCTAssertEqual(count, 1)
        XCTAssertEqual(controller.snapshot, .idle)
    }

    func testLoadWithResumeTimeAndInitialRateAppliesOnReady() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )
        let presentation = makePresentation(duration: 100, supportsSeeking: true)

        controller.load(presentation, resumeTime: 42, initialRate: 1.5)
        XCTAssertEqual(controller.snapshot.phase, .loading)
        XCTAssertEqual(controller.snapshot.currentTime, 42)
        XCTAssertEqual(controller.snapshot.rate, 1.5)
        let token = loadToken(service, at: 0)

        service.emit(.ready(token: token, duration: 100))
        XCTAssertEqual(service.seekCalls.last?.token, token)
        XCTAssertEqual(service.seekCalls.last?.time, 42)
        XCTAssertEqual(service.playCalls.last?.token, token)
        XCTAssertEqual(service.playCalls.last?.rate, 1.5)
        XCTAssertEqual(controller.snapshot.currentTime, 42)
        XCTAssertEqual(controller.snapshot.phase, .buffering)

        service.emit(.timeControlStatusChanged(token: token, status: .playing))
        XCTAssertEqual(controller.snapshot.phase, .playing)
        XCTAssertEqual(controller.snapshot.rate, 1.5)
    }

    func testInitialResumeTimeAndRateAreClamped() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(duration: 100, supportsSeeking: true),
            resumeTime: 300,
            initialRate: 5.0
        )
        XCTAssertEqual(controller.snapshot.currentTime, 100)
        XCTAssertEqual(controller.snapshot.rate, 2.0)
        let firstToken = loadToken(service, at: 0)
        service.emit(.ready(token: firstToken, duration: 100))
        XCTAssertEqual(service.seekCalls.last?.time, 100)
        XCTAssertEqual(service.playCalls.last?.rate, 2.0)

        controller.load(
            makePresentation(duration: 100, supportsSeeking: true),
            resumeTime: -5,
            initialRate: 0.1
        )
        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertEqual(controller.snapshot.rate, 0.5)
        let seekCountBeforeReady = service.seekCalls.count
        let secondToken = loadToken(service, at: 1)
        service.emit(.ready(token: secondToken, duration: 100))
        XCTAssertEqual(service.seekCalls.count, seekCountBeforeReady)
        XCTAssertEqual(service.playCalls.last?.rate, 0.5)
    }

    func testInitialResumeIgnoredForNonSeekableStream() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(duration: 100, supportsSeeking: false),
            resumeTime: 42,
            initialRate: 1.5
        )
        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertEqual(controller.snapshot.rate, 1.5)
        let token = loadToken(service, at: 0)
        service.emit(.ready(token: token, duration: 100))

        XCTAssertTrue(service.seekCalls.isEmpty)
        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertEqual(service.playCalls.last?.rate, 1.5)
    }

    func testInitialExpiredStreamPreservesResumeAndRateAcrossRefresh() async {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let freshURL = URL(string: "https://example.invalid/stream/fresh-resume")!
        let freshStream = ResolvedStream(
            playbackURL: freshURL,
            expiresAt: futureExpiry,
            isLive: false,
            supportsSeeking: true
        )
        let resolver = ScriptedStreamResolver(steps: [.stream(freshStream)])
        let controller = makeController(
            resolver: resolver,
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(
                duration: 100,
                expiresAt: Date(timeIntervalSince1970: 999_999)
            ),
            resumeTime: 40,
            initialRate: 1.25
        )
        XCTAssertTrue(service.loadCalls.isEmpty)
        XCTAssertEqual(controller.snapshot.currentTime, 40)
        XCTAssertEqual(controller.snapshot.rate, 1.25)

        await waitUntil {
            service.loadCalls.count == 1
        }
        let token = loadToken(service, at: 0)
        XCTAssertEqual(service.loadCalls[0].url, freshURL)
        XCTAssertEqual(controller.snapshot.currentTime, 40)
        XCTAssertEqual(controller.snapshot.rate, 1.25)

        service.emit(.ready(token: token, duration: 100))
        XCTAssertEqual(service.seekCalls.last?.token, token)
        XCTAssertEqual(service.seekCalls.last?.time, 40)
        XCTAssertEqual(service.playCalls.last?.rate, 1.25)
        XCTAssertEqual(controller.snapshot.currentTime, 40)
    }

    func testStopResetsResumeTimeAndInitialRate() {
        let clock = TestClock(clockStart)
        let service = InMemoryPlaybackService()
        let controller = makeController(
            resolver: ScriptedStreamResolver(steps: []),
            service: service,
            clock: clock
        )

        controller.load(
            makePresentation(duration: 100, supportsSeeking: true),
            resumeTime: 42,
            initialRate: 1.5
        )
        controller.stop()
        XCTAssertEqual(controller.snapshot, .idle)

        controller.load(makePresentation(duration: 100, supportsSeeking: true))
        XCTAssertEqual(controller.snapshot.currentTime, 0)
        XCTAssertEqual(controller.snapshot.rate, 1.0)
        let token = loadToken(service, at: 1)
        service.emit(.ready(token: token, duration: 100))
        XCTAssertTrue(service.seekCalls.isEmpty)
        XCTAssertEqual(service.playCalls.last?.rate, 1.0)
    }

    private func makeController(
        resolver: any StreamResolver,
        service: InMemoryPlaybackService,
        clock: TestClock,
        maxRefreshAttempts: Int = PlaybackController.maxRefreshAttempts
    ) -> PlaybackController {
        PlaybackController(
            resolver: resolver,
            service: service,
            now: { clock.now },
            maxRefreshAttempts: maxRefreshAttempts
        )
    }

    private func makePresentation(
        id: UUID = UUID(),
        sourceID: String = "fixture-video-1",
        duration: TimeInterval? = 100,
        playbackURL: URL? = nil,
        expiresAt: Date? = nil,
        isLive: Bool = false,
        supportsSeeking: Bool = true
    ) -> PlayerPresentation {
        let item = PlaybackItem(
            id: id,
            sourceID: sourceID,
            sourceKind: .video,
            sourceURL: URL(string: "https://example.invalid/watch/\(sourceID)")!,
            title: "Fixture Item",
            author: "Fixture Author",
            duration: duration
        )
        let stream = ResolvedStream(
            playbackURL: playbackURL ?? URL(string: "https://example.invalid/stream/fixture")!,
            expiresAt: expiresAt ?? futureExpiry,
            isLive: isLive,
            supportsSeeking: supportsSeeking
        )
        return PlayerPresentation(
            id: id,
            target: .item(item),
            title: item.title,
            duration: duration,
            stream: stream
        )
    }

    private func loadToken(_ service: InMemoryPlaybackService, at index: Int) -> UUID {
        guard service.loadCalls.indices.contains(index) else {
            XCTFail("Missing load call at index \(index)")
            return UUID()
        }
        return service.loadCalls[index].token
    }

    private func waitUntil(
        timeout: TimeInterval = 1.0,
        condition: @escaping @MainActor () async -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() {
                return
            }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}
