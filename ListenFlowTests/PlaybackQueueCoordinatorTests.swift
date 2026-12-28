import Combine
import XCTest
@testable import ListenFlow

@MainActor
final class PlaybackQueueCoordinatorTests: XCTestCase {
    private final class ManualClock {
        var now: Date

        init(_ now: Date) {
            self.now = now
        }

        func advance(by seconds: TimeInterval) {
            now = now.addingTimeInterval(seconds)
        }
    }

    private struct Harness {
        let playbackController: PlaybackController
        let service: InMemoryPlaybackService
        let store: InMemoryQueueStore
        let preferences: InMemoryPreferenceStore
        let queueController: QueueController
        let coordinator: PlaybackQueueCoordinator
        let audioSession: InMemoryAudioSessionController
        let remoteCommands: InMemoryRemoteCommandController
        let nowPlaying: InMemoryNowPlayingController
    }

    private let clockStart = Date(timeIntervalSince1970: 1_000_000)

    private var fixtureItems: [PlaybackItem] {
        SimulationFixtures.firstPage.items + SimulationFixtures.secondPage.items
    }

    private var videoItem1: PlaybackItem {
        SimulationFixtures.firstPage.items[0]
    }

    private var channelItem: PlaybackItem {
        SimulationFixtures.firstPage.items[1]
    }

    private var videoItem2: PlaybackItem {
        SimulationFixtures.secondPage.items[0]
    }

    private var videoItem3: PlaybackItem {
        SimulationFixtures.secondPage.items[1]
    }

    func testColdRestoreDoesNotResolveLoadPlayOrWrite() async {
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem2, videoItem3],
                currentItemID: videoItem3.id
            ),
            progress: [
                PlaybackProgress(
                    itemID: videoItem2.id,
                    title: videoItem2.title,
                    position: 40,
                    duration: 2400,
                    updatedAt: Date(timeIntervalSince1970: 100)
                )
            ]
        )
        let resolver = ScriptedStreamResolver(
            defaultStep: .stream(SimulationFixtures.seekableStream)
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            clock: ManualClock(clockStart),
            restoreQueue: false
        )

        await harness.queueController.restore()
        await settle()

        XCTAssertEqual(harness.queueController.queue, [videoItem2, videoItem3])
        XCTAssertEqual(harness.queueController.currentItemID, videoItem3.id)
        XCTAssertEqual(harness.queueController.recentProgress.count, 1)
        XCTAssertNil(harness.queueController.notice)
        let resolverCalls = await resolver.callCount
        XCTAssertEqual(resolverCalls, 0)
        XCTAssertTrue(harness.service.loadCalls.isEmpty)
        XCTAssertTrue(harness.service.playCalls.isEmpty)
        XCTAssertTrue(harness.service.seekCalls.isEmpty)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .idle)
        XCTAssertNil(harness.coordinator.snapshot.itemID)
        XCTAssertEqual(store.loadStateCalls, 1)
        XCTAssertEqual(store.loadRecentProgressCalls, 1)
        XCTAssertEqual(store.loadProgressCalls, 0)
        XCTAssertEqual(store.startedQueueSaves, 0)
        XCTAssertEqual(store.startedProgressSaves, 0)
    }

    func testQueuePlayResolvesBeforeLoadingAndRestoresSeekableProgress() async {
        let clock = ManualClock(clockStart)
        let storedProgress = PlaybackProgress(
            itemID: videoItem1.id,
            title: videoItem1.title,
            position: 42,
            duration: 1800,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem1, videoItem2],
                currentItemID: nil
            ),
            progress: [storedProgress]
        )
        let resolver = ScriptedStreamResolver(
            defaultStep: .stream(SimulationFixtures.seekableStream),
            requiresManualRelease: true
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            preferences: PlaybackPreferences(playbackRate: 1.5, seekStep: 30),
            clock: clock
        )
        XCTAssertEqual(harness.coordinator.seekStep, 30)
        XCTAssertTrue(harness.coordinator.isAvailable)

        let playTask = Task {
            await harness.coordinator.playFromQueue(self.videoItem1)
        }
        await resolver.waitForCallCount(1)

        let targets = await resolver.targets
        XCTAssertEqual(targets, [.item(videoItem1)])
        XCTAssertTrue(harness.service.loadCalls.isEmpty)
        XCTAssertEqual(harness.queueController.currentItemID, videoItem1.id)
        XCTAssertEqual(store.loadProgressCalls, 0)
        await harness.queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.currentItemID, videoItem1.id)

        await resolver.releaseNext()
        let presentation = await playTask.value

        guard let presentation = presentation else {
            XCTFail("Expected queue presentation")
            return
        }
        XCTAssertEqual(presentation.id, videoItem1.id)
        XCTAssertEqual(presentation.target, .item(videoItem1))
        XCTAssertEqual(presentation.title, videoItem1.title)
        XCTAssertEqual(presentation.duration, videoItem1.duration)
        XCTAssertEqual(presentation.stream, SimulationFixtures.seekableStream)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        let loadCall = harness.service.loadCalls[0]
        XCTAssertEqual(loadCall.url, SimulationFixtures.seekableStream.playbackURL)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .loading)
        XCTAssertEqual(harness.coordinator.snapshot.rate, 1.5)
        XCTAssertEqual(store.loadProgressCalls, 1)

        harness.service.emit(.ready(token: loadCall.token, duration: 1800))
        XCTAssertEqual(harness.service.seekCalls.last?.token, loadCall.token)
        XCTAssertEqual(harness.service.seekCalls.last?.time, 42)
        XCTAssertEqual(harness.service.playCalls.last?.token, loadCall.token)
        XCTAssertEqual(harness.service.playCalls.last?.rate, 1.5)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .buffering)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 42)
        XCTAssertEqual(harness.coordinator.snapshot.rate, 1.5)
        XCTAssertEqual(harness.coordinator.snapshot.itemID, videoItem1.id)
        XCTAssertEqual(harness.coordinator.snapshot.title, videoItem1.title)

        harness.service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
    }

    func testNonSeekableQueueItemStartsFromZeroWithoutReadingProgress() async {
        let clock = ManualClock(clockStart)
        let storedProgress = PlaybackProgress(
            itemID: videoItem2.id,
            title: videoItem2.title,
            position: 50,
            duration: 2400,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: [videoItem2], currentItemID: nil),
            progress: [storedProgress]
        )
        let harness = await makeHarness(
            resolver: SimulationFixtures.streamResolver,
            store: store,
            clock: clock
        )

        let presentation = await harness.coordinator.playFromQueue(videoItem2)

        XCTAssertNotNil(presentation)
        XCTAssertEqual(presentation?.stream, SimulationFixtures.nonSeekableStream)
        XCTAssertEqual(store.loadProgressCalls, 0)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        let loadCall = harness.service.loadCalls[0]
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 0)
        XCTAssertEqual(harness.coordinator.snapshot.rate, 1.0)

        harness.service.emit(.ready(token: loadCall.token, duration: 2400))
        XCTAssertTrue(harness.service.seekCalls.isEmpty)
        XCTAssertEqual(harness.service.playCalls.last?.token, loadCall.token)
        XCTAssertEqual(harness.service.playCalls.last?.rate, 1.0)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .buffering)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 0)

        harness.service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
    }

    func testResumeRuleSkipsNearEndInvalidAndNonPositiveProgress() async {
        let nearEnd = PlaybackProgress(
            itemID: videoItem1.id,
            title: videoItem1.title,
            position: 1799.5,
            duration: 1800,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let nearEndHarness = await playSeekableItem(
            videoItem1,
            storedProgress: nearEnd,
            readyDuration: 1800
        )
        XCTAssertEqual(nearEndHarness.store.loadProgressCalls, 1)
        XCTAssertTrue(nearEndHarness.service.seekCalls.isEmpty)
        XCTAssertEqual(nearEndHarness.coordinator.snapshot.currentTime, 0)

        let negativeProgress = PlaybackProgress(
            itemID: videoItem3.id,
            title: videoItem3.title,
            position: -5,
            duration: 900,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let negativeHarness = await playSeekableItem(
            videoItem3,
            storedProgress: negativeProgress,
            readyDuration: 900
        )
        XCTAssertTrue(negativeHarness.service.seekCalls.isEmpty)
        XCTAssertEqual(negativeHarness.coordinator.snapshot.currentTime, 0)

        let nanProgress = PlaybackProgress(
            itemID: videoItem3.id,
            title: videoItem3.title,
            position: .nan,
            duration: 900,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let nanHarness = await playSeekableItem(
            videoItem3,
            storedProgress: nanProgress,
            readyDuration: 900
        )
        XCTAssertTrue(nanHarness.service.seekCalls.isEmpty)
        XCTAssertEqual(nanHarness.coordinator.snapshot.currentTime, 0)
    }

    func testResumeRuleFallsBackToItemDuration() async {
        let progressWithoutDuration = PlaybackProgress(
            itemID: videoItem3.id,
            title: videoItem3.title,
            position: 120,
            duration: nil,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let fallbackHarness = await playSeekableItem(
            videoItem3,
            storedProgress: progressWithoutDuration,
            readyDuration: 900
        )
        XCTAssertEqual(fallbackHarness.service.seekCalls.last?.time, 120)
        XCTAssertEqual(fallbackHarness.coordinator.snapshot.currentTime, 120)

        let progressWithShorterDuration = PlaybackProgress(
            itemID: videoItem3.id,
            title: videoItem3.title,
            position: 80,
            duration: 100,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let storedHarness = await playSeekableItem(
            videoItem3,
            storedProgress: progressWithShorterDuration,
            readyDuration: 100
        )
        XCTAssertEqual(storedHarness.service.seekCalls.last?.time, 80)
        XCTAssertEqual(storedHarness.coordinator.snapshot.currentTime, 80)
    }

    func testEndedForcesZeroProgressAndAutoAdvancesToNextQueueItem() async {
        let clock = ManualClock(clockStart)
        let firstProgress = PlaybackProgress(
            itemID: videoItem1.id,
            title: videoItem1.title,
            position: 20,
            duration: 1800,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let nextProgress = PlaybackProgress(
            itemID: videoItem3.id,
            title: videoItem3.title,
            position: 30,
            duration: 100,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem1, videoItem3],
                currentItemID: nil
            ),
            progress: [firstProgress, nextProgress]
        )
        let harness = await makeHarness(
            resolver: SimulationFixtures.streamResolver,
            store: store,
            clock: clock
        )

        let firstPresentation = await harness.coordinator.playFromQueue(videoItem1)
        XCTAssertNotNil(firstPresentation)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        let firstLoad = harness.service.loadCalls[0]
        harness.service.emit(.ready(token: firstLoad.token, duration: 1800))
        XCTAssertEqual(harness.service.seekCalls.last?.time, 20)
        harness.service.emit(.timeControlStatusChanged(token: firstLoad.token, status: .playing))
        harness.service.emit(.timeUpdated(token: firstLoad.token, time: 80))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 80)

        harness.service.emit(.ended(token: firstLoad.token))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .ended)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 1800)
        XCTAssertEqual(harness.queueController.currentItemID, videoItem3.id)

        await waitUntil {
            harness.service.loadCalls.count == 2
                && harness.coordinator.snapshot.itemID == self.videoItem3.id
        }
        XCTAssertEqual(harness.service.loadCalls.count, 2)
        let secondLoad = harness.service.loadCalls[1]
        XCTAssertNotEqual(secondLoad.token, firstLoad.token)
        XCTAssertEqual(secondLoad.url, SimulationFixtures.seekableStream.playbackURL)
        await waitUntil {
            store.savedProgress.contains {
                $0.itemID == self.videoItem1.id && $0.position == 0
            }
        }
        XCTAssertTrue(
            store.savedProgress.contains {
                $0.itemID == videoItem1.id && $0.position == 0
            }
        )
        XCTAssertEqual(
            store.savedProgress.last {
                $0.itemID == videoItem1.id
            }?.duration,
            1800
        )

        harness.service.emit(.ready(token: secondLoad.token, duration: 100))
        XCTAssertEqual(harness.service.seekCalls.last?.token, secondLoad.token)
        XCTAssertEqual(harness.service.seekCalls.last?.time, 30)
        XCTAssertEqual(harness.service.playCalls.last?.token, secondLoad.token)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .buffering)
        harness.service.emit(.timeControlStatusChanged(token: secondLoad.token, status: .playing))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)

        harness.service.emit(.ended(token: secondLoad.token))
        await waitUntil {
            store.savedProgress.contains {
                $0.itemID == self.videoItem3.id && $0.position == 0
            }
        }
        await settle()
        XCTAssertEqual(harness.coordinator.snapshot.phase, .ended)
        XCTAssertEqual(harness.queueController.currentItemID, videoItem3.id)
        XCTAssertEqual(harness.service.loadCalls.count, 2)
        XCTAssertTrue(
            store.savedProgress.contains {
                $0.itemID == videoItem3.id && $0.position == 0
            }
        )
    }

    func testAutoAdvanceUsesLatestReorderedQueueOrder() async {
        let clock = ManualClock(clockStart)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem1, videoItem2, videoItem3],
                currentItemID: nil
            )
        )
        let harness = await makeHarness(
            resolver: SimulationFixtures.streamResolver,
            store: store,
            clock: clock
        )
        harness.queueController.moveQueue(from: IndexSet(integer: 1), to: 3)
        XCTAssertEqual(
            harness.queueController.queue.map(\.id),
            [videoItem1.id, videoItem3.id, videoItem2.id]
        )
        await harness.queueController.awaitPendingQueueWrites()

        let presentation = await harness.coordinator.playFromQueue(videoItem1)
        XCTAssertNotNil(presentation)
        let firstLoad = harness.service.loadCalls[0]
        harness.service.emit(.ready(token: firstLoad.token, duration: 1800))
        harness.service.emit(.timeControlStatusChanged(token: firstLoad.token, status: .playing))

        harness.service.emit(.ended(token: firstLoad.token))

        await waitUntil {
            harness.service.loadCalls.count == 2
                && harness.coordinator.snapshot.itemID == self.videoItem3.id
        }
        XCTAssertEqual(harness.service.loadCalls.count, 2)
        XCTAssertEqual(harness.queueController.currentItemID, videoItem3.id)
        XCTAssertEqual(harness.coordinator.snapshot.itemID, videoItem3.id)
        XCTAssertEqual(harness.coordinator.snapshot.title, videoItem3.title)
        await harness.queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.currentItemID, videoItem3.id)
        XCTAssertEqual(
            store.storedState.items.map(\.id),
            [videoItem1.id, videoItem3.id, videoItem2.id]
        )
    }

    func testProgressIsThrottledAndForcedOnPauseToggleSwitchAndStop() async {
        let clock = ManualClock(clockStart)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem1, videoItem3],
                currentItemID: nil
            )
        )
        let harness = await makeHarness(
            resolver: SimulationFixtures.streamResolver,
            store: store,
            clock: clock,
            progressInterval: 5
        )

        let firstPresentation = await harness.coordinator.playFromQueue(videoItem1)
        XCTAssertNotNil(firstPresentation)
        let firstLoad = harness.service.loadCalls[0]
        harness.service.emit(.ready(token: firstLoad.token, duration: 100))
        harness.service.emit(.timeControlStatusChanged(token: firstLoad.token, status: .playing))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        await waitUntil {
            store.savedProgress.count == 1
        }
        XCTAssertEqual(store.savedProgress.map(\.position), [0])

        clock.advance(by: 5)
        harness.service.emit(.timeUpdated(token: firstLoad.token, time: 10))
        await waitUntil {
            store.savedProgress.count == 2
        }
        XCTAssertEqual(store.savedProgress.map(\.position), [0, 10])

        clock.advance(by: 1)
        harness.service.emit(.timeUpdated(token: firstLoad.token, time: 11))
        await Task.yield()
        XCTAssertEqual(store.savedProgress.count, 2)

        clock.advance(by: 4)
        harness.service.emit(.timeUpdated(token: firstLoad.token, time: 12))
        await waitUntil {
            store.savedProgress.count == 3
        }
        XCTAssertEqual(store.savedProgress.map(\.position), [0, 10, 12])

        harness.coordinator.pause()
        await waitUntil {
            store.savedProgress.count == 4
        }
        XCTAssertEqual(store.savedProgress.map(\.position), [0, 10, 12, 12])
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)

        harness.coordinator.pause()
        await settle()
        XCTAssertEqual(store.savedProgress.count, 4)

        harness.coordinator.play()
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        clock.advance(by: 10)
        harness.service.emit(.timeUpdated(token: firstLoad.token, time: 20))
        await waitUntil {
            store.savedProgress.count == 5
        }
        XCTAssertEqual(store.savedProgress.map(\.position), [0, 10, 12, 12, 20])

        harness.coordinator.seek(to: 40)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 40)
        harness.coordinator.togglePlayback()
        XCTAssertEqual(harness.coordinator.snapshot.phase, .paused)
        await waitUntil {
            store.savedProgress.count == 6
        }
        XCTAssertEqual(store.savedProgress.map(\.position), [0, 10, 12, 12, 20, 40])

        harness.coordinator.togglePlayback()
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        clock.advance(by: 5)
        harness.service.emit(.timeUpdated(token: firstLoad.token, time: 50))
        await waitUntil {
            store.savedProgress.count == 7
        }
        XCTAssertEqual(store.savedProgress.map(\.position), [0, 10, 12, 12, 20, 40, 50])

        let secondPresentation = await harness.coordinator.playFromQueue(videoItem3)
        XCTAssertNotNil(secondPresentation)
        await waitUntil {
            store.savedProgress.count == 8
        }
        XCTAssertEqual(store.savedProgress.last?.itemID, videoItem1.id)
        XCTAssertEqual(store.savedProgress.last?.position, 50)
        XCTAssertEqual(harness.service.loadCalls.count, 2)
        XCTAssertEqual(harness.queueController.currentItemID, videoItem3.id)

        harness.coordinator.stop()
        await waitUntil {
            store.savedProgress.count == 9
        }
        XCTAssertEqual(store.savedProgress.last?.itemID, videoItem3.id)
        XCTAssertEqual(store.savedProgress.last?.position, 0)
        XCTAssertEqual(store.savedProgress.map(\.position), [0, 10, 12, 12, 20, 40, 50, 50, 0])

        let secondLoad = harness.service.loadCalls[1]
        harness.service.emit(.timeUpdated(token: secondLoad.token, time: 77))
        harness.service.emit(.ended(token: secondLoad.token))
        harness.service.emit(.timeUpdated(token: firstLoad.token, time: 88))
        await settle()
        XCTAssertEqual(harness.coordinator.snapshot.phase, .idle)
        XCTAssertNil(harness.coordinator.snapshot.itemID)
        XCTAssertEqual(store.savedProgress.count, 9)
        XCTAssertEqual(harness.service.loadCalls.count, 2)
    }

    func testDirectLoadRestoresProgressAndTracksQueueMembershipWithoutAutoPlay() async {
        let clock = ManualClock(clockStart)
        let outsideItem = PlaybackItem(
            id: UUID(),
            sourceID: "fixture-outside",
            sourceKind: .video,
            sourceURL: URL(string: "https://example.invalid/watch/fixture-outside")!,
            title: "队列外条目",
            author: "示例频道",
            artworkURL: nil,
            duration: 100
        )
        let outsideProgress = PlaybackProgress(
            itemID: outsideItem.id,
            title: outsideItem.title,
            position: 25,
            duration: 100,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let queuedProgress = PlaybackProgress(
            itemID: videoItem1.id,
            title: videoItem1.title,
            position: 10,
            duration: 100,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem1, videoItem3],
                currentItemID: videoItem1.id
            ),
            progress: [outsideProgress, queuedProgress]
        )
        let resolver = ScriptedStreamResolver(
            defaultStep: .stream(SimulationFixtures.seekableStream)
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            preferences: PlaybackPreferences(playbackRate: 1.25, seekStep: 20),
            clock: clock
        )
        let outsidePresentation = PlayerPresentation(
            id: outsideItem.id,
            target: .item(outsideItem),
            title: outsideItem.title,
            duration: outsideItem.duration,
            stream: SimulationFixtures.seekableStream
        )

        harness.coordinator.load(outsidePresentation)
        await waitUntil {
            harness.service.loadCalls.count == 1
        }
        XCTAssertEqual(store.loadProgressCalls, 1)
        XCTAssertNil(harness.queueController.currentItemID)
        await harness.queueController.awaitPendingQueueWrites()
        XCTAssertNil(store.storedState.currentItemID)
        XCTAssertEqual(store.storedState.items, [videoItem1, videoItem3])
        let outsideLoad = harness.service.loadCalls[0]
        XCTAssertEqual(outsideLoad.url, SimulationFixtures.seekableStream.playbackURL)
        XCTAssertEqual(harness.coordinator.snapshot.itemID, outsideItem.id)
        XCTAssertEqual(harness.coordinator.snapshot.rate, 1.25)

        harness.service.emit(.ready(token: outsideLoad.token, duration: 100))
        XCTAssertEqual(harness.service.seekCalls.last?.time, 25)
        XCTAssertEqual(harness.service.playCalls.last?.rate, 1.25)
        harness.service.emit(.timeControlStatusChanged(token: outsideLoad.token, status: .playing))
        harness.service.emit(.timeUpdated(token: outsideLoad.token, time: 60))
        harness.service.emit(.ended(token: outsideLoad.token))
        await waitUntil {
            store.savedProgress.contains {
                $0.itemID == outsideItem.id && $0.position == 0
            }
        }
        await settle()
        let resolverCallsBeforeQueuedLoad = await resolver.callCount
        XCTAssertEqual(resolverCallsBeforeQueuedLoad, 0)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .ended)
        XCTAssertEqual(harness.coordinator.snapshot.itemID, outsideItem.id)
        XCTAssertNil(harness.queueController.currentItemID)

        let queuedPresentation = PlayerPresentation(
            id: videoItem1.id,
            target: .item(videoItem1),
            title: videoItem1.title,
            duration: videoItem1.duration,
            stream: SimulationFixtures.seekableStream
        )
        harness.coordinator.load(queuedPresentation)
        await waitUntil {
            harness.service.loadCalls.count == 2
                && harness.coordinator.snapshot.itemID == self.videoItem1.id
        }
        XCTAssertEqual(harness.queueController.currentItemID, videoItem1.id)
        await harness.queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.currentItemID, videoItem1.id)
        XCTAssertEqual(store.loadProgressCalls, 2)
        XCTAssertEqual(
            store.savedProgress.last {
                $0.itemID == outsideItem.id
            }?.position,
            0
        )

        let queuedLoad = harness.service.loadCalls[1]
        harness.service.emit(.ready(token: queuedLoad.token, duration: 100))
        XCTAssertEqual(harness.service.seekCalls.last?.time, 10)
        harness.service.emit(.timeControlStatusChanged(token: queuedLoad.token, status: .playing))
        harness.service.emit(.ended(token: queuedLoad.token))
        await waitUntil {
            harness.service.loadCalls.count == 3
                && harness.coordinator.snapshot.itemID == self.videoItem3.id
        }
        XCTAssertEqual(harness.queueController.currentItemID, videoItem3.id)
        let resolverCalls = await resolver.callCount
        XCTAssertEqual(resolverCalls, 1)
        let targets = await resolver.targets
        XCTAssertEqual(targets, [.item(videoItem3)])
    }

    func testPublicLinkDirectLoadDoesNotReadProgressOrAutoAdvance() async {
        let clock = ManualClock(clockStart)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem1, videoItem3],
                currentItemID: videoItem1.id
            )
        )
        let resolver = ScriptedStreamResolver(
            defaultStep: .stream(SimulationFixtures.seekableStream)
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            clock: clock
        )
        let presentation = PlayerPresentation(
            target: .publicLink(SimulationFixtures.publicLink),
            title: "公开链接",
            duration: 120,
            stream: SimulationFixtures.seekableStream
        )

        harness.coordinator.load(presentation)
        await waitUntil {
            harness.service.loadCalls.count == 1
        }
        XCTAssertEqual(store.loadProgressCalls, 0)
        XCTAssertNil(harness.queueController.currentItemID)
        await harness.queueController.awaitPendingQueueWrites()
        XCTAssertNil(store.storedState.currentItemID)
        XCTAssertEqual(store.storedState.items, [videoItem1, videoItem3])
        XCTAssertEqual(store.startedQueueSaves, 1)

        let loadCall = harness.service.loadCalls[0]
        harness.service.emit(.ready(token: loadCall.token, duration: 120))
        harness.service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        harness.service.emit(.timeUpdated(token: loadCall.token, time: 30))
        harness.service.emit(.ended(token: loadCall.token))
        await settle()

        XCTAssertEqual(harness.coordinator.snapshot.phase, .ended)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        let resolverCalls = await resolver.callCount
        XCTAssertEqual(resolverCalls, 0)
        XCTAssertTrue(store.savedProgress.isEmpty)
        XCTAssertEqual(harness.queueController.queue, [videoItem1, videoItem3])
        XCTAssertNil(harness.queueController.currentItemID)
    }

    func testExplicitLoadForwardsResumeTimeAndInitialRateWithoutReadingProgress() async {
        let clock = ManualClock(clockStart)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: [videoItem1], currentItemID: nil)
        )
        let resolver = ScriptedStreamResolver(
            defaultStep: .stream(SimulationFixtures.seekableStream)
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            clock: clock
        )
        let presentation = PlayerPresentation(
            id: videoItem1.id,
            target: .item(videoItem1),
            title: videoItem1.title,
            duration: 100,
            stream: SimulationFixtures.seekableStream
        )

        harness.coordinator.load(presentation, resumeTime: 55, initialRate: 2.0)

        XCTAssertEqual(harness.service.loadCalls.count, 1)
        XCTAssertEqual(store.loadProgressCalls, 0)
        let loadCall = harness.service.loadCalls[0]
        XCTAssertEqual(harness.coordinator.snapshot.rate, 2.0)
        XCTAssertEqual(harness.queueController.currentItemID, videoItem1.id)
        await harness.queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.currentItemID, videoItem1.id)

        harness.service.emit(.ready(token: loadCall.token, duration: 100))
        XCTAssertEqual(harness.service.seekCalls.last?.time, 55)
        XCTAssertEqual(harness.service.playCalls.last?.rate, 2.0)
        let resolverCalls = await resolver.callCount
        XCTAssertEqual(resolverCalls, 0)
    }

    func testSupersededResolveResultsAndOldEventsAreDiscarded() async {
        let clock = ManualClock(clockStart)
        let streamA = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/a")!,
            expiresAt: Date(timeIntervalSince1970: 4_000_000_000),
            isLive: false,
            supportsSeeking: true
        )
        let streamB = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/b")!,
            expiresAt: Date(timeIntervalSince1970: 4_000_000_000),
            isLive: false,
            supportsSeeking: false
        )
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem1, videoItem3],
                currentItemID: nil
            )
        )
        let resolver = ScriptedStreamResolver(
            steps: [.stream(streamA), .stream(streamB)],
            defaultStep: .failure(.requestFailed),
            requiresManualRelease: true
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            clock: clock
        )

        let firstTask = Task {
            await harness.coordinator.playFromQueue(self.videoItem1)
        }
        await resolver.waitForCallCount(1)
        let secondTask = Task {
            await harness.coordinator.playFromQueue(self.videoItem3)
        }
        await resolver.waitForCallCount(2)

        await resolver.releaseNext()
        let firstResult = await firstTask.value
        XCTAssertNil(firstResult)
        XCTAssertTrue(harness.service.loadCalls.isEmpty)

        await resolver.releaseNext()
        let secondResult = await secondTask.value

        guard let presentation = secondResult else {
            XCTFail("Expected second queue presentation")
            return
        }
        XCTAssertEqual(presentation.stream, streamB)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        XCTAssertEqual(harness.service.loadCalls[0].url, streamB.playbackURL)
        let targets = await resolver.targets
        XCTAssertEqual(targets, [.item(videoItem1), .item(videoItem3)])
        XCTAssertEqual(store.loadProgressCalls, 0)
        XCTAssertEqual(harness.queueController.currentItemID, videoItem3.id)
        await harness.queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.currentItemID, videoItem3.id)
        XCTAssertEqual(harness.coordinator.snapshot.itemID, videoItem3.id)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .loading)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 0)

        let newToken = harness.service.loadCalls[0].token
        let staleToken = UUID()
        harness.service.emit(.ready(token: staleToken, duration: 80))
        harness.service.emit(.timeControlStatusChanged(token: staleToken, status: .playing))
        harness.service.emit(.timeUpdated(token: staleToken, time: 15))
        harness.service.emit(.ended(token: staleToken))
        harness.service.emit(.failed(token: staleToken, error: .itemFailed))
        await settle()

        XCTAssertEqual(harness.coordinator.snapshot.phase, .loading)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 0)
        XCTAssertTrue(harness.service.playCalls.isEmpty)
        XCTAssertTrue(store.savedProgress.isEmpty)

        harness.service.emit(.ready(token: newToken, duration: 50))
        harness.service.emit(.timeControlStatusChanged(token: newToken, status: .playing))
        clock.advance(by: 5)
        harness.service.emit(.timeUpdated(token: newToken, time: 12))
        await waitUntil {
            store.savedProgress.contains {
                $0.itemID == self.videoItem3.id && $0.position == 12
            }
        }
        XCTAssertTrue(
            store.savedProgress.allSatisfy { $0.itemID == videoItem3.id }
        )
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 12)
    }

    func testStopDuringResolveDiscardsResultAndNeverLoads() async {
        let clock = ManualClock(clockStart)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: [videoItem1], currentItemID: nil)
        )
        let resolver = ScriptedStreamResolver(
            defaultStep: .stream(SimulationFixtures.seekableStream),
            requiresManualRelease: true
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            clock: clock
        )

        let playTask = Task {
            await harness.coordinator.playFromQueue(self.videoItem1)
        }
        await resolver.waitForCallCount(1)

        harness.coordinator.stop()
        await resolver.releaseNext()
        let result = await playTask.value

        XCTAssertNil(result)
        let resolverCalls = await resolver.callCount
        XCTAssertEqual(resolverCalls, 1)
        XCTAssertTrue(harness.service.loadCalls.isEmpty)
        XCTAssertTrue(harness.service.playCalls.isEmpty)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .idle)
        XCTAssertNil(harness.coordinator.snapshot.itemID)
        XCTAssertEqual(store.loadProgressCalls, 0)
        XCTAssertTrue(store.savedProgress.isEmpty)
    }

    func testResolveFailureReportsNoticeWithoutLoadingService() async {
        let clock = ManualClock(clockStart)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: [channelItem], currentItemID: nil)
        )
        let harness = await makeHarness(
            resolver: SimulationFixtures.streamResolver,
            store: store,
            clock: clock
        )

        let result = await harness.coordinator.playFromQueue(channelItem)

        XCTAssertNil(result)
        XCTAssertTrue(harness.service.loadCalls.isEmpty)
        XCTAssertTrue(harness.service.playCalls.isEmpty)
        XCTAssertEqual(harness.queueController.notice, "请先选择频道中的内容")

        let cancelledStore = InMemoryQueueStore(
            state: QueuePersistedState(items: [videoItem1], currentItemID: nil)
        )
        let cancelledResolver = ScriptedStreamResolver(steps: [.failure(.cancelled)])
        let cancelledHarness = await makeHarness(
            resolver: cancelledResolver,
            store: cancelledStore,
            clock: ManualClock(clockStart)
        )

        let cancelledResult = await cancelledHarness.coordinator.playFromQueue(videoItem1)

        XCTAssertNil(cancelledResult)
        XCTAssertNil(cancelledHarness.queueController.notice)
        XCTAssertTrue(cancelledHarness.service.loadCalls.isEmpty)
    }

    func testMidPlaybackExpiryRefreshPreservesItemRateProgressAndIgnoresStaleEvents() async {
        let clock = ManualClock(clockStart)
        let shortStream = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/short")!,
            expiresAt: clockStart.addingTimeInterval(5),
            isLive: false,
            supportsSeeking: true
        )
        let freshStream = ResolvedStream(
            playbackURL: URL(string: "https://example.invalid/stream/refreshed")!,
            expiresAt: Date(timeIntervalSince1970: 4_000_000_000),
            isLive: false,
            supportsSeeking: true
        )
        let resolver = ScriptedStreamResolver(
            steps: [.stream(shortStream), .stream(freshStream)],
            defaultStep: .failure(.requestFailed)
        )
        let storedProgress = PlaybackProgress(
            itemID: videoItem1.id,
            title: videoItem1.title,
            position: 20,
            duration: 100,
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: [videoItem1], currentItemID: nil),
            progress: [storedProgress]
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            preferences: PlaybackPreferences(playbackRate: 1.5, seekStep: 25),
            clock: clock
        )

        let presentation = await harness.coordinator.playFromQueue(videoItem1)
        XCTAssertNotNil(presentation)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        let oldToken = harness.service.loadCalls[0].token
        XCTAssertEqual(harness.service.loadCalls[0].url, shortStream.playbackURL)
        harness.service.emit(.ready(token: oldToken, duration: 100))
        XCTAssertEqual(harness.service.seekCalls.last?.time, 20)
        XCTAssertEqual(harness.service.playCalls.last?.rate, 1.5)
        harness.service.emit(.timeControlStatusChanged(token: oldToken, status: .playing))
        harness.service.emit(.timeUpdated(token: oldToken, time: 30))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 30)

        clock.advance(by: 10)
        harness.service.emit(.timeUpdated(token: oldToken, time: 31))

        await waitUntil {
            harness.service.loadCalls.count == 2
        }
        let refreshedToken = harness.service.loadCalls[1].token
        XCTAssertNotEqual(refreshedToken, oldToken)
        XCTAssertEqual(harness.service.loadCalls[1].url, freshStream.playbackURL)
        XCTAssertTrue(
            harness.service.stopCalls.contains(
                InMemoryPlaybackService.StopCall(token: oldToken)
            )
        )
        let targets = await resolver.targets
        XCTAssertEqual(targets, [.item(videoItem1), .item(videoItem1)])
        let resolverCalls = await resolver.callCount
        XCTAssertEqual(resolverCalls, 2)
        XCTAssertEqual(store.loadProgressCalls, 1)
        XCTAssertEqual(harness.queueController.currentItemID, videoItem1.id)
        XCTAssertEqual(harness.coordinator.snapshot.itemID, videoItem1.id)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 31)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .loading)

        harness.service.emit(.ready(token: refreshedToken, duration: 100))
        XCTAssertEqual(harness.service.seekCalls.last?.token, refreshedToken)
        XCTAssertEqual(harness.service.seekCalls.last?.time, 31)
        XCTAssertEqual(harness.service.playCalls.last?.token, refreshedToken)
        XCTAssertEqual(harness.service.playCalls.last?.rate, 1.5)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .buffering)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 31)

        harness.service.emit(.timeControlStatusChanged(token: refreshedToken, status: .playing))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertEqual(harness.coordinator.snapshot.rate, 1.5)

        harness.service.emit(.timeUpdated(token: oldToken, time: 99))
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 31)
        await settle()
        XCTAssertFalse(store.savedProgress.contains { $0.position == 99 })

        clock.advance(by: 5)
        harness.service.emit(.timeUpdated(token: refreshedToken, time: 35))
        await waitUntil {
            store.savedProgress.contains {
                $0.itemID == self.videoItem1.id && $0.position == 35
            } && harness.queueController.recentProgress.first?.position == 35
        }
        XCTAssertFalse(store.savedProgress.isEmpty)
        XCTAssertTrue(
            store.savedProgress.allSatisfy {
                $0.itemID == videoItem1.id && $0.position != 99
            }
        )
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 35)
        XCTAssertEqual(harness.queueController.recentProgress.first?.position, 35)
    }

    func testRemovingActiveQueueItemFlushesProgressStopsAndDoesNotAutoPlay() async {
        let clock = ManualClock(clockStart)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [videoItem1, videoItem3],
                currentItemID: videoItem1.id
            )
        )
        let resolver = ScriptedStreamResolver(
            defaultStep: .stream(SimulationFixtures.seekableStream)
        )
        let harness = await makeHarness(
            resolver: resolver,
            store: store,
            clock: clock
        )

        let presentation = await harness.coordinator.playFromQueue(videoItem1)
        XCTAssertNotNil(presentation)
        let loadCall = harness.service.loadCalls[0]
        harness.service.emit(.ready(token: loadCall.token, duration: 100))
        harness.service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        harness.service.emit(.timeUpdated(token: loadCall.token, time: 30))
        XCTAssertEqual(harness.coordinator.snapshot.phase, .playing)
        XCTAssertEqual(harness.coordinator.snapshot.currentTime, 30)

        harness.queueController.removeFromQueue(at: IndexSet(integer: 0))

        await waitUntil {
            store.savedProgress.contains {
                $0.itemID == self.videoItem1.id && $0.position == 30
            }
        }
        await settle()
        XCTAssertEqual(store.savedProgress.last?.itemID, videoItem1.id)
        XCTAssertEqual(store.savedProgress.last?.position, 30)
        XCTAssertEqual(harness.coordinator.snapshot.phase, .idle)
        XCTAssertNil(harness.coordinator.snapshot.itemID)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        let resolverCalls = await resolver.callCount
        XCTAssertEqual(resolverCalls, 1)
        XCTAssertEqual(harness.queueController.queue, [videoItem3])
        await harness.queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.items, [videoItem3])
        XCTAssertEqual(store.storedState.currentItemID, videoItem3.id)

        harness.service.emit(.timeUpdated(token: loadCall.token, time: 55))
        harness.service.emit(.ended(token: loadCall.token))
        await settle()
        XCTAssertEqual(harness.coordinator.snapshot.phase, .idle)
        XCTAssertEqual(store.savedProgress.last?.position, 30)
        XCTAssertEqual(harness.service.loadCalls.count, 1)
        let resolverCallsAfterStaleEvents = await resolver.callCount
        XCTAssertEqual(resolverCallsAfterStaleEvents, 1)
    }

    func testRateIsClampedPersistedAndAppliedToNextPlayback() async {
        let clock = ManualClock(clockStart)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: [videoItem1], currentItemID: nil)
        )
        let harness = await makeHarness(
            resolver: SimulationFixtures.streamResolver,
            store: store,
            preferences: PlaybackPreferences(playbackRate: 1.25, seekStep: 20),
            clock: clock
        )
        XCTAssertEqual(harness.coordinator.seekStep, 20)

        harness.coordinator.setRate(0.1)
        XCTAssertEqual(harness.preferences.preferences.playbackRate, 0.5)
        XCTAssertEqual(harness.preferences.preferences.seekStep, 20)
        XCTAssertEqual(harness.preferences.saveCalls.count, 1)
        XCTAssertEqual(
            harness.preferences.saveCalls.last,
            PlaybackPreferences(playbackRate: 0.5, seekStep: 20)
        )

        harness.coordinator.setRate(.nan)
        XCTAssertEqual(harness.preferences.saveCalls.count, 1)
        XCTAssertEqual(harness.preferences.preferences.playbackRate, 0.5)

        let presentation = await harness.coordinator.playFromQueue(videoItem1)
        XCTAssertNotNil(presentation)
        let loadCall = harness.service.loadCalls[0]
        harness.service.emit(.ready(token: loadCall.token, duration: 100))
        XCTAssertEqual(harness.service.playCalls.last?.rate, 0.5)
        XCTAssertEqual(harness.coordinator.snapshot.rate, 0.5)

        harness.service.emit(.timeControlStatusChanged(token: loadCall.token, status: .playing))
        harness.coordinator.setRate(5.0)
        XCTAssertEqual(harness.preferences.preferences.playbackRate, 2.0)
        XCTAssertEqual(harness.preferences.preferences.seekStep, 20)
        XCTAssertEqual(harness.preferences.saveCalls.count, 2)
        XCTAssertEqual(harness.service.rateCalls.last?.rate, 2.0)
        XCTAssertEqual(harness.coordinator.snapshot.rate, 2.0)
        XCTAssertEqual(harness.coordinator.seekStep, 20)
    }

    func testPlaybackPreferencesClampRateAndNormalizeSeekStep() {
        XCTAssertEqual(
            PlaybackPreferences(playbackRate: 9, seekStep: 0),
            PlaybackPreferences(playbackRate: 2.0, seekStep: 15)
        )
        XCTAssertEqual(
            PlaybackPreferences(playbackRate: -1, seekStep: -10),
            PlaybackPreferences(playbackRate: 0.5, seekStep: 15)
        )
        XCTAssertEqual(
            PlaybackPreferences(playbackRate: .nan, seekStep: .nan),
            .standard
        )
        XCTAssertEqual(PlaybackPreferences.clampedRate(.infinity), 1.0)
        XCTAssertEqual(PlaybackPreferences.normalizedSeekStep(.infinity), 15)
        XCTAssertEqual(PlaybackPreferences.normalizedSeekStep(30), 30)
        XCTAssertEqual(
            PlaybackPreferences(playbackRate: 1.5, seekStep: 30),
            PlaybackPreferences(playbackRate: 1.5, seekStep: 30)
        )
    }

    func testUserDefaultsPreferenceStoreRoundTripsOnlyRateAndSeekStep() {
        let suiteName = "ListenFlowPreferenceStoreTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create suite defaults")
            return
        }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults.removePersistentDomain(forName: suiteName)

        let store = UserDefaultsPreferenceStore(defaults: defaults)
        XCTAssertEqual(store.load(), .standard)

        let preferences = PlaybackPreferences(playbackRate: 1.5, seekStep: 30)
        store.save(preferences)
        XCTAssertEqual(store.load(), preferences)

        let storedKeys = Set(
            defaults.dictionaryRepresentation().keys.filter {
                $0.hasPrefix("listenflow.")
            }
        )
        XCTAssertEqual(
            storedKeys,
            ["listenflow.playbackRate", "listenflow.seekStep"]
        )

        defaults.set(99.0, forKey: "listenflow.playbackRate")
        defaults.set(0.0, forKey: "listenflow.seekStep")
        XCTAssertEqual(
            store.load(),
            PlaybackPreferences(playbackRate: 2.0, seekStep: 15)
        )

        store.save(PlaybackPreferences(playbackRate: .nan, seekStep: -5))
        XCTAssertEqual(store.load(), .standard)
    }

    private func playSeekableItem(
        _ item: PlaybackItem,
        storedProgress: PlaybackProgress?,
        readyDuration: TimeInterval
    ) async -> Harness {
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: [item], currentItemID: nil),
            progress: storedProgress.map { [$0] } ?? []
        )
        let harness = await makeHarness(
            resolver: SimulationFixtures.streamResolver,
            store: store,
            clock: ManualClock(clockStart)
        )
        let presentation = await harness.coordinator.playFromQueue(item)
        XCTAssertNotNil(presentation)
        if let loadCall = harness.service.loadCalls.last {
            harness.service.emit(.ready(token: loadCall.token, duration: readyDuration))
        }
        return harness
    }

    private func makeHarness(
        resolver: any StreamResolver,
        store: InMemoryQueueStore,
        preferences: PlaybackPreferences = .standard,
        clock: ManualClock? = nil,
        progressInterval: TimeInterval = 5,
        restoreQueue: Bool = true
    ) async -> Harness {
        let queueController = QueueController(
            store: store,
            entitlementPublisher: Just<ProEntitlementState>(.free).eraseToAnyPublisher()
        )
        if restoreQueue {
            await queueController.restore()
        }
        let preferenceStore = InMemoryPreferenceStore(preferences: preferences)
        let service = InMemoryPlaybackService()
        let now: @MainActor () -> Date
        if let clock = clock {
            now = { clock.now }
        } else {
            now = { Date() }
        }
        let playbackController = PlaybackController(
            resolver: resolver,
            service: service,
            now: now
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
            now: now,
            progressInterval: progressInterval
        )
        return Harness(
            playbackController: playbackController,
            service: service,
            store: store,
            preferences: preferenceStore,
            queueController: queueController,
            coordinator: coordinator,
            audioSession: audioSession,
            remoteCommands: remoteCommands,
            nowPlaying: nowPlaying
        )
    }

    private func settle() async {
        await Task.yield()
        try? await Task.sleep(nanoseconds: 20_000_000)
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
