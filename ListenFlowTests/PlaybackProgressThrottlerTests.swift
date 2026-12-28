import XCTest
@testable import ListenFlow

@MainActor
final class PlaybackProgressThrottlerTests: XCTestCase {
    private final class ManualClock {
        var now: Date

        init(_ now: Date) {
            self.now = now
        }

        func advance(by seconds: TimeInterval) {
            now = now.addingTimeInterval(seconds)
        }
    }

    private let startDate = Date(timeIntervalSince1970: 1_000_000)

    func testNonForceSavesRequireActivePhaseAndElapsedInterval() async {
        let clock = ManualClock(startDate)
        let store = InMemoryQueueStore()
        let throttler = makeThrottler(store: store, clock: clock)
        let itemID = UUID()

        let inactivePhases: [PlaybackPhase] = [
            .idle,
            .loading,
            .paused,
            .ended,
            .failed(.cancelled)
        ]
        for phase in inactivePhases {
            throttler.submit(
                makeProgress(itemID: itemID, position: 10, updatedAt: clock.now),
                phase: phase
            )
        }
        await throttler.awaitPendingWrites()
        XCTAssertTrue(store.savedProgress.isEmpty)

        throttler.submit(
            makeProgress(itemID: itemID, position: 10, updatedAt: clock.now),
            phase: .playing
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10])

        clock.advance(by: 1)
        throttler.submit(
            makeProgress(itemID: itemID, position: 12, updatedAt: clock.now),
            phase: .playing
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10])

        clock.advance(by: 4)
        throttler.submit(
            makeProgress(itemID: itemID, position: 12, updatedAt: clock.now),
            phase: .buffering
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10, 12])
        XCTAssertEqual(store.savedProgress.last?.duration, 100)

        clock.advance(by: 10)
        throttler.submit(
            makeProgress(itemID: itemID, position: 12, updatedAt: clock.now),
            phase: .playing
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10, 12])
    }

    func testForceBypassesPhaseIntervalAndDuplicatePosition() async {
        let clock = ManualClock(startDate)
        let store = InMemoryQueueStore()
        let throttler = makeThrottler(store: store, clock: clock)
        let itemID = UUID()

        throttler.submit(
            makeProgress(itemID: itemID, position: 10, updatedAt: clock.now),
            phase: .playing
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10])

        clock.advance(by: 1)
        throttler.submit(
            makeProgress(itemID: itemID, position: 13, updatedAt: clock.now),
            phase: .paused
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10])

        throttler.submit(
            makeProgress(itemID: itemID, position: 13, updatedAt: clock.now),
            phase: .paused,
            force: true
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10, 13])

        throttler.submit(
            makeProgress(itemID: itemID, position: 13, updatedAt: clock.now),
            phase: .paused,
            force: true
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10, 13, 13])

        throttler.submit(
            makeProgress(itemID: itemID, position: 0, updatedAt: clock.now),
            phase: .ended,
            force: true
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(store.savedProgress.map(\.position), [10, 13, 13, 0])
    }

    func testInvalidPositionsAreIgnoredAndDurationIsSanitized() async {
        let clock = ManualClock(startDate)
        let store = InMemoryQueueStore()
        let throttler = makeThrottler(store: store, clock: clock)
        let itemID = UUID()

        throttler.submit(
            makeProgress(itemID: itemID, position: .nan, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        throttler.submit(
            makeProgress(itemID: itemID, position: -1, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        throttler.submit(
            makeProgress(itemID: itemID, position: .infinity, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        await throttler.awaitPendingWrites()
        XCTAssertTrue(store.savedProgress.isEmpty)

        throttler.submit(
            makeProgress(itemID: itemID, position: 150, duration: 100, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        await throttler.awaitPendingWrites()
        throttler.submit(
            makeProgress(itemID: itemID, position: 80, duration: Double.nan, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        await throttler.awaitPendingWrites()
        throttler.submit(
            makeProgress(itemID: itemID, position: 30, duration: 0, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        await throttler.awaitPendingWrites()
        throttler.submit(
            makeProgress(itemID: itemID, position: 20, duration: Double.infinity, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        await throttler.awaitPendingWrites()

        XCTAssertEqual(store.savedProgress.map(\.position), [100, 80, 30, 20])
        XCTAssertEqual(store.savedProgress[0].duration, 100)
        XCTAssertNil(store.savedProgress[1].duration)
        XCTAssertNil(store.savedProgress[2].duration)
        XCTAssertNil(store.savedProgress[3].duration)
    }

    func testWritesAreSerializedInSubmissionOrder() async {
        let clock = ManualClock(startDate)
        let store = InMemoryQueueStore()
        store.holdProgressSaves = true
        let throttler = makeThrottler(store: store, clock: clock)
        let itemID = UUID()

        throttler.submit(
            makeProgress(itemID: itemID, position: 1, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        throttler.submit(
            makeProgress(itemID: itemID, position: 2, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        throttler.submit(
            makeProgress(itemID: itemID, position: 3, updatedAt: clock.now),
            phase: .playing,
            force: true
        )

        await waitUntil {
            store.startedProgressSaves == 1
        }
        XCTAssertEqual(store.startedProgressSaves, 1)
        XCTAssertTrue(store.savedProgress.isEmpty)

        store.releaseProgressSaves()
        await throttler.awaitPendingWrites()

        XCTAssertEqual(store.startedProgressSaves, 3)
        XCTAssertEqual(store.savedProgress.map(\.position), [1, 2, 3])
        XCTAssertEqual(store.storedProgress[itemID]?.position, 3)
    }

    func testFailureReportsErrorAndLaterWritesStillSucceed() async {
        let clock = ManualClock(startDate)
        let store = InMemoryQueueStore()
        let throttler = makeThrottler(store: store, clock: clock)
        let itemID = UUID()
        var savedPositions: [TimeInterval] = []
        var errors: [QueueStoreError] = []

        throttler.onSaved = { progress in
            savedPositions.append(progress.position)
        }
        throttler.onError = { error in
            errors.append(error)
        }
        store.saveProgressError = .persistenceUnavailable

        throttler.submit(
            makeProgress(itemID: itemID, position: 10, updatedAt: clock.now),
            phase: .playing,
            force: true
        )
        await throttler.awaitPendingWrites()
        XCTAssertEqual(errors, [.persistenceUnavailable])
        XCTAssertTrue(savedPositions.isEmpty)
        XCTAssertTrue(store.savedProgress.isEmpty)

        store.saveProgressError = nil
        throttler.submit(
            makeProgress(itemID: itemID, position: 20, updatedAt: clock.now),
            phase: .paused,
            force: true
        )
        await throttler.awaitPendingWrites()

        XCTAssertEqual(savedPositions, [20])
        XCTAssertEqual(store.savedProgress.map(\.position), [20])
        XCTAssertEqual(errors, [.persistenceUnavailable])
    }

    private func makeThrottler(
        store: InMemoryQueueStore,
        clock: ManualClock,
        minimumInterval: TimeInterval = 5
    ) -> PlaybackProgressThrottler {
        PlaybackProgressThrottler(
            store: store,
            now: { clock.now },
            minimumInterval: minimumInterval
        )
    }

    private func makeProgress(
        itemID: UUID,
        position: TimeInterval,
        duration: TimeInterval? = 100,
        updatedAt: Date
    ) -> PlaybackProgress {
        PlaybackProgress(
            itemID: itemID,
            title: "Fixture",
            position: position,
            duration: duration,
            updatedAt: updatedAt
        )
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
