import Combine
import XCTest
@testable import ListenFlow

@MainActor
final class PlaybackSystemIntegrationTests: XCTestCase {
    private struct Harness {
        let playbackController: PlaybackController
        let service: InMemoryPlaybackService
        let store: InMemoryQueueStore
        let queueController: QueueController
        let coordinator: PlaybackQueueCoordinator
        let audioSession: InMemoryAudioSessionController
        let remoteCommands: InMemoryRemoteCommandController
        let nowPlaying: InMemoryNowPlayingController
    }

    private var seekableItem: PlaybackItem {
        SimulationFixtures.firstPage.items[0]
    }

    private var nonSeekableItem: PlaybackItem {
        SimulationFixtures.secondPage.items[0]
    }

    private func makeHarness(queue: [PlaybackItem] = []) -> Harness {
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: queue, currentItemID: nil)
        )
        let queueController = QueueController(
            store: store,
            entitlementPublisher: Just<ProEntitlementState>(.free).eraseToAnyPublisher()
        )
        let preferenceStore = InMemoryPreferenceStore()
        let service = InMemoryPlaybackService()
        let resolver = SimulationFixtures.streamResolver
        let playbackController = PlaybackController(
            resolver: resolver,
            service: service,
            now: { SimulationFixtures.referenceDate }
        )
        let audioSession = InMemoryAudioSessionController()
        let remoteCommands = InMemoryRemoteCommandController()
        let nowPlaying = InMemoryNowPlayingController()
        let coordinator = PlaybackQueueCoordinator(
            playbackController: playbackController,
            resolver: resolver,
            queueController: queueController,
            store: store,
            preferenceStore: preferenceStore,
            audioSession: audioSession,
            remoteCommands: remoteCommands,
            nowPlaying: nowPlaying,
            now: { SimulationFixtures.referenceDate }
        )
        return Harness(
            playbackController: playbackController,
            service: service,
            store: store,
            queueController: queueController,
            coordinator: coordinator,
            audioSession: audioSession,
            remoteCommands: remoteCommands,
            nowPlaying: nowPlaying
        )
    }

    private func makePresentation(
        for item: PlaybackItem,
        stream: ResolvedStream
    ) -> PlayerPresentation {
        PlayerPresentation(
            id: item.id,
            target: .item(item),
            title: item.title,
            duration: item.duration,
            stream: stream
        )
    }

    @discardableResult
    private func startPlayingDirect(
        _ harness: Harness,
        item: PlaybackItem,
        stream: ResolvedStream? = nil,
        readyDuration: TimeInterval? = nil
    ) async -> InMemoryPlaybackService.LoadCall? {
        let presentation = makePresentation(
            for: item,
            stream: stream ?? SimulationFixtures.seekableStream
        )
        harness.coordinator.load(presentation)
        await waitUntil {
            harness.service.loadCalls.count == 1
        }
        guard let loadCall = harness.service.loadCalls.first else {
            return nil
        }
        harness.service.emit(.ready(token: loadCall.token, duration: readyDuration ?? item.duration))
        harness.service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        return loadCall
    }

    func testSeekableLoadActivatesSessionAndRegistersCommandsBeforeLoading() async {
        let harness = makeHarness()
        let item = seekableItem
        let service = harness.service
        let audioSession = harness.audioSession
        var loadCallsAtActivation: Int?
        var loadCallsAtRegistration: Int?
        var audioSessionActiveAtRegistration: Bool?

        audioSession.onActivate = {
            loadCallsAtActivation = service.loadCalls.count
        }
        harness.remoteCommands.onRegister = {
            loadCallsAtRegistration = service.loadCalls.count
            audioSessionActiveAtRegistration = audioSession.isActive
        }

        harness.coordinator.load(
            makePresentation(for: item, stream: SimulationFixtures.seekableStream)
        )
        await waitUntil {
            harness.service.loadCalls.count == 1
        }

        XCTAssertEqual(harness.audioSession.activateCalls, 1)
        XCTAssertTrue(harness.audioSession.isActive)
        XCTAssertEqual(harness.remoteCommands.registerCallCount, 1)
        XCTAssertTrue(harness.remoteCommands.isRegistered)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        XCTAssertEqual(loadCallsAtActivation, 0)
        XCTAssertEqual(loadCallsAtRegistration, 0)
        XCTAssertEqual(audioSessionActiveAtRegistration, true)

        XCTAssertEqual(harness.coordinator.snapshot.phase, .loading)
        XCTAssertEqual(harness.nowPlaying.currentState?.title, item.title)
        XCTAssertEqual(harness.nowPlaying.currentState?.duration, item.duration)
        XCTAssertEqual(harness.nowPlaying.currentState?.elapsedTime, 0)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackRate, 0)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackState, NowPlayingPlaybackState.paused)
        XCTAssertTrue(harness.remoteCommands.capabilities.canPlay)
        XCTAssertTrue(harness.remoteCommands.capabilities.canPause)
        XCTAssertTrue(harness.remoteCommands.capabilities.canTogglePlayPause)
        XCTAssertFalse(harness.remoteCommands.capabilities.canSeekForward)
        XCTAssertFalse(harness.remoteCommands.capabilities.canSeekBackward)
        XCTAssertFalse(harness.remoteCommands.capabilities.canChangePlaybackPosition)
    }

    func testRemoteCommandsForwardPlaybackAndClampedSeeks() async {
        let harness = makeHarness()
        let item = seekableItem
        guard let loadCall = await startPlayingDirect(harness, item: item) else {
            XCTFail("Expected a load call")
            return
        }
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertTrue(harness.remoteCommands.capabilities.canPlay)
        XCTAssertTrue(harness.remoteCommands.capabilities.canPause)
        XCTAssertTrue(harness.remoteCommands.capabilities.canTogglePlayPause)
        XCTAssertTrue(harness.remoteCommands.capabilities.canSeekForward)
        XCTAssertTrue(harness.remoteCommands.capabilities.canSeekBackward)
        XCTAssertTrue(harness.remoteCommands.capabilities.canChangePlaybackPosition)

        harness.service.emit(.timeUpdated(token: loadCall.token, time: 100))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 100)
        XCTAssertEqual(harness.nowPlaying.currentState?.elapsedTime, 100)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackState, NowPlayingPlaybackState.playing)

        XCTAssertEqual(harness.nowPlaying.currentState?.playbackRate, 1.0)

        XCTAssertTrue(harness.remoteCommands.send(.seekForward))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 115)
        XCTAssertEqual(harness.service.seekCalls.last?.time, 115)
        XCTAssertEqual(harness.service.seekCalls.last?.token, loadCall.token)

        XCTAssertTrue(harness.remoteCommands.send(.pause))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.pauseCalls.last, loadCall.token)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackState, NowPlayingPlaybackState.paused)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackRate, 0)

        XCTAssertTrue(harness.remoteCommands.send(.seekBackward))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 100)
        XCTAssertEqual(harness.service.seekCalls.last?.time, 100)
        XCTAssertEqual(harness.nowPlaying.currentState?.elapsedTime, 100)

        let playCallsBeforeResume = harness.service.playCalls.count
        XCTAssertTrue(harness.remoteCommands.send(.play))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertEqual(harness.service.playCalls.count, playCallsBeforeResume + 1)
        XCTAssertEqual(harness.service.playCalls.last?.token, loadCall.token)

        XCTAssertTrue(harness.remoteCommands.send(.togglePlayPause))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.pauseCalls.count, 2)

        XCTAssertTrue(harness.remoteCommands.send(.changePlaybackPosition(400)))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 400)
        XCTAssertEqual(harness.service.seekCalls.last?.time, 400)

        XCTAssertTrue(harness.remoteCommands.send(.changePlaybackPosition(99_999)))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, item.duration)
        XCTAssertEqual(harness.service.seekCalls.last?.time, item.duration)

        XCTAssertTrue(harness.remoteCommands.send(.changePlaybackPosition(-30)))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 0)
        XCTAssertEqual(harness.service.seekCalls.last?.time, 0)
    }

    func testNonSeekableStreamDisablesSeekCommands() async {
        let harness = makeHarness()
        let item = nonSeekableItem
        guard let loadCall = await startPlayingDirect(
            harness,
            item: item,
            stream: SimulationFixtures.nonSeekableStream,
            readyDuration: item.duration
        ) else {
            XCTFail("Expected a load call")
            return
        }
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertTrue(harness.remoteCommands.capabilities.canPlay)
        XCTAssertTrue(harness.remoteCommands.capabilities.canPause)
        XCTAssertTrue(harness.remoteCommands.capabilities.canTogglePlayPause)
        XCTAssertFalse(harness.remoteCommands.capabilities.canSeekForward)
        XCTAssertFalse(harness.remoteCommands.capabilities.canSeekBackward)
        XCTAssertFalse(harness.remoteCommands.capabilities.canChangePlaybackPosition)

        harness.service.emit(.timeUpdated(token: loadCall.token, time: 12))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 12)

        XCTAssertFalse(harness.remoteCommands.send(.seekForward))
        XCTAssertFalse(harness.remoteCommands.send(.seekBackward))
        XCTAssertFalse(harness.remoteCommands.send(.changePlaybackPosition(20)))
        XCTAssertTrue(harness.service.seekCalls.isEmpty)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 12)
    }

    func testRemoteCommandsRejectedWhenIdleOrFailed() async {
        let harness = makeHarness()
        XCTAssertFalse(harness.remoteCommands.isRegistered)
        XCTAssertFalse(harness.remoteCommands.send(.play))
        XCTAssertEqual(harness.remoteCommands.capabilities, RemoteCommandCapabilities.none)

        harness.coordinator.play()
        harness.coordinator.togglePlayback()
        XCTAssertEqual(harness.audioSession.activateCalls, 0)
        XCTAssertEqual(harness.remoteCommands.registerCallCount, 0)
        XCTAssertTrue(harness.nowPlaying.updates.isEmpty)

        let item = seekableItem
        harness.coordinator.load(
            makePresentation(for: item, stream: SimulationFixtures.liveStream)
        )

        XCTAssertEqual(
            harness.coordinator.snapshot.phase,
            .failed(.resolver(.liveContentUnsupported))
        )
        XCTAssertTrue(harness.service.loadCalls.isEmpty)
        XCTAssertFalse(harness.remoteCommands.send(.play))
        XCTAssertFalse(harness.remoteCommands.send(.pause))
        XCTAssertFalse(harness.remoteCommands.send(.togglePlayPause))
        XCTAssertFalse(harness.remoteCommands.send(.seekForward))
        XCTAssertFalse(harness.remoteCommands.capabilities.canPlay)
        XCTAssertFalse(harness.remoteCommands.capabilities.canPause)
        XCTAssertFalse(harness.remoteCommands.capabilities.canTogglePlayPause)
        XCTAssertFalse(harness.remoteCommands.capabilities.canSeekForward)
        XCTAssertFalse(harness.remoteCommands.capabilities.canSeekBackward)
        XCTAssertFalse(harness.remoteCommands.capabilities.canChangePlaybackPosition)

        harness.coordinator.stop()
        XCTAssertEqual(harness.remoteCommands.unregisterCallCount, 1)
        XCTAssertFalse(harness.remoteCommands.isRegistered)
        XCTAssertEqual(harness.audioSession.deactivateCalls, 1)
        XCTAssertEqual(harness.nowPlaying.clearCallCount, 1)
    }

    func testInterruptionBeganPausesAndEndedWithoutOptionDoesNotResume() async {
        let harness = makeHarness()
        let item = seekableItem
        guard let loadCall = await startPlayingDirect(harness, item: item) else {
            XCTFail("Expected a load call")
            return
        }
        harness.service.emit(.timeUpdated(token: loadCall.token, time: 60))
        let playCallsBefore = harness.service.playCalls.count

        harness.audioSession.send(.interruptionBegan)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.pauseCalls.count, 1)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackState, NowPlayingPlaybackState.paused)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackRate, 0)

        harness.audioSession.send(.interruptionEnded(shouldResume: false))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.playCalls.count, playCallsBefore)
        XCTAssertEqual(harness.audioSession.activateCalls, 1)

        harness.audioSession.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.playCalls.count, playCallsBefore)
        XCTAssertEqual(harness.audioSession.activateCalls, 1)
    }

    func testInterruptionEndedResumesAfterActivePlaybackWhenShouldResume() async {
        let harness = makeHarness()
        guard (await startPlayingDirect(harness, item: seekableItem)) != nil else {
            XCTFail("Expected a load call")
            return
        }
        let playCallsBefore = harness.service.playCalls.count

        harness.audioSession.send(.interruptionBegan)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.pauseCalls.count, 1)

        harness.audioSession.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertEqual(harness.service.playCalls.count, playCallsBefore + 1)
        XCTAssertEqual(harness.audioSession.activateCalls, 2)
        XCTAssertTrue(harness.audioSession.isActive)
        XCTAssertEqual(harness.remoteCommands.registerCallCount, 1)
        XCTAssertEqual(harness.remoteCommands.unregisterCallCount, 0)
    }

    func testInterruptionDoesNotResumeWhenPausedBeforeInterruption() async {
        let harness = makeHarness()
        guard (await startPlayingDirect(harness, item: seekableItem)) != nil else {
            XCTFail("Expected a load call")
            return
        }
        harness.coordinator.pause()
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        let playCallsBefore = harness.service.playCalls.count
        let pauseCallsBefore = harness.service.pauseCalls.count

        harness.audioSession.send(.interruptionBegan)
        XCTAssertEqual(harness.service.pauseCalls.count, pauseCallsBefore)

        harness.audioSession.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.playCalls.count, playCallsBefore)
        XCTAssertEqual(harness.audioSession.activateCalls, 1)
    }

    func testInterruptionDuringBufferingPausesAndResumesWhenAllowed() async {
        let harness = makeHarness()
        guard let loadCall = await startPlayingDirect(harness, item: seekableItem) else {
            XCTFail("Expected a load call")
            return
        }
        harness.service.emit(
            .timeControlStatusChanged(token: loadCall.token, status: .waitingToPlay)
        )
        XCTAssertEqual(harness.coordinator.snapshot.phase, .buffering)
        let playCallsBefore = harness.service.playCalls.count

        harness.audioSession.send(.interruptionBegan)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.pauseCalls.count, 1)

        harness.audioSession.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .buffering)
        XCTAssertEqual(harness.service.playCalls.count, playCallsBefore + 1)
        XCTAssertEqual(harness.audioSession.activateCalls, 2)

        harness.service.emit(
            .timeControlStatusChanged(token: loadCall.token, status: .playing)
        )
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
    }

    func testRouteChangeOldDeviceUnavailablePausesWithoutAutoResume() async {
        let harness = makeHarness()
        guard (await startPlayingDirect(harness, item: seekableItem)) != nil else {
            XCTFail("Expected a load call")
            return
        }
        let playCallsBefore = harness.service.playCalls.count

        harness.audioSession.send(.routeChanged(.oldDeviceUnavailable))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.pauseCalls.count, 1)
        XCTAssertEqual(harness.audioSession.deactivateCalls, 0)
        XCTAssertTrue(harness.audioSession.isActive)

        harness.audioSession.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        XCTAssertEqual(harness.service.playCalls.count, playCallsBefore)
    }

    func testStopClearsNowPlayingUnregistersCommandsAndDeactivatesSession() async {
        let harness = makeHarness()
        guard (await startPlayingDirect(harness, item: seekableItem)) != nil else {
            XCTFail("Expected a load call")
            return
        }
        XCTAssertTrue(harness.audioSession.isActive)
        XCTAssertTrue(harness.remoteCommands.isRegistered)
        XCTAssertNotNil(harness.nowPlaying.currentState)

        harness.coordinator.stop()
        XCTAssertEqual(harness.coordinator.snapshot.phase, .idle)
        XCTAssertEqual(harness.audioSession.deactivateCalls, 1)
        XCTAssertFalse(harness.audioSession.isActive)
        XCTAssertEqual(harness.remoteCommands.unregisterCallCount, 1)
        XCTAssertFalse(harness.remoteCommands.isRegistered)
        XCTAssertEqual(harness.remoteCommands.capabilities, RemoteCommandCapabilities.none)
        XCTAssertEqual(harness.nowPlaying.clearCallCount, 1)
        XCTAssertNil(harness.nowPlaying.currentState)
        XCTAssertFalse(harness.remoteCommands.send(.play))

        harness.coordinator.stop()
        XCTAssertEqual(harness.audioSession.deactivateCalls, 1)
        XCTAssertEqual(harness.remoteCommands.unregisterCallCount, 1)
        XCTAssertEqual(harness.nowPlaying.clearCallCount, 1)
    }

    func testQueueRemovalTearsDownSystemIntegration() async {
        let harness = makeHarness()
        let item = seekableItem
        harness.queueController.addToQueue(item)
        let presentation = await harness.coordinator.playFromQueue(item)
        XCTAssertNotNil(presentation)
        guard let loadCall = harness.service.loadCalls.first else {
            XCTFail("Expected a load call")
            return
        }
        harness.service.emit(.ready(token: loadCall.token, duration: item.duration))
        harness.service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertTrue(harness.audioSession.isActive)
        XCTAssertTrue(harness.remoteCommands.isRegistered)
        XCTAssertNotNil(harness.nowPlaying.currentState)

        harness.queueController.removeFromQueue(at: IndexSet(integer: 0))
        XCTAssertTrue(harness.queueController.queue.isEmpty)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .idle)
        XCTAssertEqual(harness.audioSession.deactivateCalls, 1)
        XCTAssertFalse(harness.audioSession.isActive)
        XCTAssertEqual(harness.remoteCommands.unregisterCallCount, 1)
        XCTAssertFalse(harness.remoteCommands.isRegistered)
        XCTAssertEqual(harness.nowPlaying.clearCallCount, 1)
        XCTAssertNil(harness.nowPlaying.currentState)
    }

    func testNowPlayingTracksMetadataRateAndEndedState() async {
        let harness = makeHarness()
        let item = seekableItem
        harness.coordinator.load(
            makePresentation(for: item, stream: SimulationFixtures.seekableStream)
        )
        await waitUntil {
            harness.service.loadCalls.count == 1
        }
        guard let loadCall = harness.service.loadCalls.first else {
            XCTFail("Expected a load call")
            return
        }
        XCTAssertEqual(harness.coordinator.snapshot.phase, .loading)
        XCTAssertEqual(
            harness.nowPlaying.currentState,
            NowPlayingState(
                title: item.title,
                duration: item.duration,
                elapsedTime: 0,
                playbackRate: 0,
                playbackState: .paused
            )
        )

        harness.service.emit(.ready(token: loadCall.token, duration: 1600))
        harness.service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        harness.service.emit(.timeUpdated(token: loadCall.token, time: 120.5))
        XCTAssertEqual(
            harness.nowPlaying.currentState,
            NowPlayingState(
                title: item.title,
                duration: 1600,
                elapsedTime: 120.5,
                playbackRate: 1.0,
                playbackState: .playing
            )
        )

        harness.coordinator.setRate(1.5)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackRate, 1.5)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackState, NowPlayingPlaybackState.playing)

        harness.service.emit(.timeUpdated(token: loadCall.token, time: 5000))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 1600)
        XCTAssertEqual(harness.nowPlaying.currentState?.elapsedTime, 1600)

        harness.coordinator.pause()
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackState, NowPlayingPlaybackState.paused)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackRate, 0)
        XCTAssertEqual(harness.nowPlaying.currentState?.elapsedTime, 1600)

        harness.service.emit(.ended(token: loadCall.token))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .ended)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackState, NowPlayingPlaybackState.paused)
        XCTAssertEqual(harness.nowPlaying.currentState?.playbackRate, 0)
        XCTAssertEqual(harness.nowPlaying.currentState?.elapsedTime, 1600)
    }

    func testAudioSessionActivationFailureIsRetriedOnNextPlay() async {
        let harness = makeHarness()
        harness.audioSession.activateResult = false
        guard (await startPlayingDirect(harness, item: seekableItem)) != nil else {
            XCTFail("Expected a load call")
            return
        }
        XCTAssertEqual(harness.audioSession.activateCalls, 1)
        XCTAssertFalse(harness.audioSession.isActive)
        XCTAssertTrue(harness.remoteCommands.isRegistered)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)

        harness.audioSession.activateResult = true
        harness.coordinator.pause()
        harness.coordinator.play()
        XCTAssertEqual(harness.audioSession.activateCalls, 2)
        XCTAssertTrue(harness.audioSession.isActive)
        XCTAssertEqual(harness.remoteCommands.registerCallCount, 1)
    }

    func testRemoteCommandHandlerDoesNotRetainCoordinator() async {
        let store = InMemoryQueueStore()
        let queueController = QueueController(
            store: store,
            entitlementPublisher: Just<ProEntitlementState>(.free).eraseToAnyPublisher()
        )
        let service = InMemoryPlaybackService()
        let resolver = SimulationFixtures.streamResolver
        let audioSession = InMemoryAudioSessionController()
        let remoteCommands = InMemoryRemoteCommandController()
        let nowPlaying = InMemoryNowPlayingController()
        let item = seekableItem
        weak var weakCoordinator: PlaybackQueueCoordinator?
        var coordinator: PlaybackQueueCoordinator? = PlaybackQueueCoordinator(
            playbackController: PlaybackController(
                resolver: resolver,
                service: service,
                now: { SimulationFixtures.referenceDate }
            ),
            resolver: resolver,
            queueController: queueController,
            store: store,
            preferenceStore: InMemoryPreferenceStore(),
            audioSession: audioSession,
            remoteCommands: remoteCommands,
            nowPlaying: nowPlaying,
            now: { SimulationFixtures.referenceDate }
        )
        weakCoordinator = coordinator
        coordinator?.load(
            makePresentation(for: item, stream: SimulationFixtures.seekableStream)
        )
        await waitUntil {
            service.loadCalls.count == 1
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertNotNil(weakCoordinator)
        XCTAssertTrue(remoteCommands.isRegistered)

        coordinator = nil
        XCTAssertNil(weakCoordinator)
        XCTAssertFalse(remoteCommands.send(.play))
    }

    private func waitUntil(
        timeout: TimeInterval = 1.0,
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}
