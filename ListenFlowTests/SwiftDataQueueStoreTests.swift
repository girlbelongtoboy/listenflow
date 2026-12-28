import SwiftData
import XCTest
@testable import ListenFlow

@MainActor
final class SwiftDataQueueStoreTests: XCTestCase {
    private struct ContainerCreationFailure: Error {}

    func testSaveAndLoadQueueRoundTripsOrderAndOptionals() async throws {
        let container = try makeContainer()
        let store = SwiftDataQueueStore(container: container)
        let fullItem = makeItem(
            sourceID: "fixture-full",
            sourceKind: .video,
            title: "完整条目",
            author: "示例作者",
            artworkURL: URL(string: "https://example.invalid/artwork/full"),
            duration: 1800
        )
        let minimalItem = makeItem(
            sourceID: "fixture-minimal",
            sourceKind: .channel,
            title: "最简条目",
            author: nil,
            artworkURL: nil,
            duration: nil
        )

        try await store.saveQueue([fullItem, minimalItem], currentItemID: minimalItem.id)

        let state = try await store.loadState()
        XCTAssertEqual(state.items, [fullItem, minimalItem])
        XCTAssertEqual(state.currentItemID, minimalItem.id)

        let queue = try await store.loadQueue()
        XCTAssertEqual(queue, [fullItem, minimalItem])
    }

    func testSaveQueueReplacesEntriesAndNormalizesDuplicatesAndCurrent() async throws {
        let container = try makeContainer()
        let store = SwiftDataQueueStore(container: container)
        let itemA = makeItem(sourceID: "a", title: "A")
        let itemB = makeItem(sourceID: "b", title: "B")
        let itemC = makeItem(sourceID: "c", title: "C")

        try await store.saveQueue([itemA, itemB], currentItemID: itemA.id)
        try await store.saveQueue(
            [itemB, itemC, itemB],
            currentItemID: UUID()
        )

        let normalized = try await store.loadState()
        XCTAssertEqual(normalized.items, [itemB, itemC])
        XCTAssertNil(normalized.currentItemID)

        try await store.saveQueue([itemC, itemA], currentItemID: itemA.id)
        let replaced = try await store.loadState()
        XCTAssertEqual(replaced.items, [itemC, itemA])
        XCTAssertEqual(replaced.currentItemID, itemA.id)

        try await store.saveQueue([], currentItemID: itemA.id)
        let empty = try await store.loadState()
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertNil(empty.currentItemID)
    }

    func testLoadStateSkipsMalformedEntriesAndRepairsStaleCurrent() async throws {
        let container = try makeContainer()
        let validFirst = makeItem(sourceID: "valid-1", title: "有效一")
        let validSecond = makeItem(sourceID: "valid-2", title: "有效二")
        let seedContext = ModelContext(container)

        seedContext.insert(
            QueueEntryRecord(
                id: UUID(),
                position: 0,
                sourceID: "bad-kind",
                sourceKindRaw: "unknown",
                sourceURLString: "https://example.invalid/watch/bad-kind",
                title: "未知类型",
                author: nil,
                artworkURLString: nil,
                duration: nil
            )
        )
        seedContext.insert(
            QueueEntryRecord(
                id: UUID(),
                position: 1,
                sourceID: "   ",
                sourceKindRaw: PlaybackItem.SourceKind.video.rawValue,
                sourceURLString: "https://example.invalid/watch/bad-source",
                title: "空来源",
                author: nil,
                artworkURLString: nil,
                duration: nil
            )
        )
        seedContext.insert(
            QueueEntryRecord(
                id: UUID(),
                position: 2,
                sourceID: "bad-title",
                sourceKindRaw: PlaybackItem.SourceKind.video.rawValue,
                sourceURLString: "https://example.invalid/watch/bad-title",
                title: "  ",
                author: nil,
                artworkURLString: nil,
                duration: nil
            )
        )
        seedContext.insert(QueueEntryRecord(item: validFirst, position: 3))
        seedContext.insert(
            QueueEntryRecord(
                id: validSecond.id,
                position: 4,
                sourceID: validSecond.sourceID,
                sourceKindRaw: validSecond.sourceKind.rawValue,
                sourceURLString: validSecond.sourceURL.absoluteString,
                title: validSecond.title,
                author: nil,
                artworkURLString: nil,
                duration: -10
            )
        )
        seedContext.insert(
            PlaybackStateRecord(
                key: PlaybackStateRecord.singletonKey,
                currentItemID: UUID(),
                updatedAt: Date(timeIntervalSince1970: 500)
            )
        )
        try seedContext.save()

        let store = SwiftDataQueueStore(container: container)
        let state = try await store.loadState()

        let expectedSecond = PlaybackItem(
            id: validSecond.id,
            sourceID: validSecond.sourceID,
            sourceKind: validSecond.sourceKind,
            sourceURL: validSecond.sourceURL,
            title: validSecond.title,
            author: nil,
            artworkURL: nil,
            duration: nil
        )
        XCTAssertEqual(state.items, [validFirst, expectedSecond])
        XCTAssertNil(state.currentItemID)

        let verificationContext = ModelContext(container)
        let stateRecords = try verificationContext.fetch(FetchDescriptor<PlaybackStateRecord>())
        XCTAssertEqual(stateRecords.count, 1)
        XCTAssertNil(stateRecords.first?.currentItemID)
    }

    func testProgressUpsertSanitizeAndRecentOrdering() async throws {
        let container = try makeContainer()
        let store = SwiftDataQueueStore(container: container)
        let itemA = UUID()
        let itemB = UUID()
        let itemC = UUID()
        let itemD = UUID()
        let t1 = Date(timeIntervalSince1970: 100)
        let t2 = Date(timeIntervalSince1970: 200)
        let t3 = Date(timeIntervalSince1970: 300)
        let t4 = Date(timeIntervalSince1970: 400)
        let t5 = Date(timeIntervalSince1970: 500)

        try await store.saveProgress(
            PlaybackProgress(
                itemID: itemA,
                title: "A",
                position: 10,
                duration: 100,
                updatedAt: t1
            )
        )
        try await store.saveProgress(
            PlaybackProgress(
                itemID: itemA,
                title: "A 更新",
                position: 150,
                duration: 100,
                updatedAt: t2
            )
        )

        let updatedA = try await store.loadProgress(itemID: itemA)
        XCTAssertEqual(updatedA?.title, "A 更新")
        XCTAssertEqual(updatedA?.position, 100)
        XCTAssertEqual(updatedA?.duration, 100)
        XCTAssertEqual(updatedA?.updatedAt, t2)

        try await store.saveProgress(
            PlaybackProgress(
                itemID: itemB,
                title: "B",
                position: 5,
                duration: nil,
                updatedAt: t3
            )
        )
        try await store.saveProgress(
            PlaybackProgress(
                itemID: itemC,
                title: "C",
                position: 40,
                duration: Double.nan,
                updatedAt: t4
            )
        )

        let recentAll = try await store.loadRecentProgress(limit: 10)
        XCTAssertEqual(recentAll.map(\.itemID), [itemC, itemB, itemA])
        XCTAssertNil(recentAll[0].duration)

        let recentTopTwo = try await store.loadRecentProgress(limit: 2)
        XCTAssertEqual(recentTopTwo.map(\.itemID), [itemC, itemB])

        let recentTopOne = try await store.loadRecentProgress(limit: 1)
        XCTAssertEqual(recentTopOne.map(\.itemID), [itemC])

        var recentEmpty = try await store.loadRecentProgress(limit: 0)
        XCTAssertTrue(recentEmpty.isEmpty)

        try await store.saveProgress(
            PlaybackProgress(
                itemID: itemB,
                title: "B 无效",
                position: -1,
                duration: 100,
                updatedAt: t4
            )
        )
        try await store.saveProgress(
            PlaybackProgress(
                itemID: itemB,
                title: "B 无效",
                position: Double.nan,
                duration: 100,
                updatedAt: t4
            )
        )
        let unchangedB = try await store.loadProgress(itemID: itemB)
        XCTAssertEqual(unchangedB?.position, 5)
        XCTAssertEqual(unchangedB?.title, "B")

        try await store.saveProgress(
            PlaybackProgress(
                itemID: itemD,
                title: "D",
                position: 30,
                duration: -5,
                updatedAt: t5
            )
        )
        let normalizedD = try await store.loadProgress(itemID: itemD)
        XCTAssertEqual(normalizedD?.position, 30)
        XCTAssertNil(normalizedD?.duration)

        let missing = try await store.loadProgress(itemID: UUID())
        XCTAssertNil(missing)

        recentEmpty = try await store.loadRecentProgress(limit: 1)
        XCTAssertEqual(recentEmpty.map(\.itemID), [itemD])
    }

    func testMalformedProgressRecordIsSkipped() async throws {
        let container = try makeContainer()
        let validID = UUID()
        let malformedID = UUID()
        let seedContext = ModelContext(container)
        seedContext.insert(
            PlaybackProgressRecord(
                itemID: malformedID,
                title: "异常进度",
                position: -5,
                duration: -1,
                updatedAt: Date(timeIntervalSince1970: 500)
            )
        )
        seedContext.insert(
            PlaybackProgressRecord(
                itemID: validID,
                title: "有效进度",
                position: 20,
                duration: 100,
                updatedAt: Date(timeIntervalSince1970: 100)
            )
        )
        try seedContext.save()

        let store = SwiftDataQueueStore(container: container)
        let malformed = try await store.loadProgress(itemID: malformedID)
        XCTAssertNil(malformed)

        let recent = try await store.loadRecentProgress(limit: 10)
        XCTAssertEqual(recent.map(\.itemID), [validID])
    }

    func testFailedQueueSaveRollsBackAtomicReplacement() async throws {
        let container = try makeContainer()
        let itemA = makeItem(sourceID: "a", title: "A")
        let itemB = makeItem(sourceID: "b", title: "B")
        let itemC = makeItem(sourceID: "c", title: "C")
        let store = SwiftDataQueueStore(container: container)
        try await store.saveQueue([itemA], currentItemID: itemA.id)

        let failingStore = SwiftDataQueueStore(
            container: container,
            saveHandler: { _ in
                throw QueueStoreError.persistenceUnavailable
            }
        )
        do {
            try await failingStore.saveQueue([itemB, itemC], currentItemID: itemB.id)
            XCTFail("Expected queue save failure")
        } catch let error as QueueStoreError {
            XCTAssertEqual(error, .persistenceUnavailable)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let verificationStore = SwiftDataQueueStore(container: container)
        let state = try await verificationStore.loadState()
        XCTAssertEqual(state.items, [itemA])
        XCTAssertEqual(state.currentItemID, itemA.id)
    }

    func testFailedProgressSaveRollsBackUpsert() async throws {
        let container = try makeContainer()
        let itemID = UUID()
        let store = SwiftDataQueueStore(container: container)
        try await store.saveProgress(
            PlaybackProgress(
                itemID: itemID,
                title: "原始",
                position: 10,
                duration: 100,
                updatedAt: Date(timeIntervalSince1970: 100)
            )
        )

        let failingStore = SwiftDataQueueStore(
            container: container,
            saveHandler: { _ in
                throw NSError(domain: "ListenFlowTests", code: 1)
            }
        )
        do {
            try await failingStore.saveProgress(
                PlaybackProgress(
                    itemID: itemID,
                    title: "未保存",
                    position: 40,
                    duration: 100,
                    updatedAt: Date(timeIntervalSince1970: 200)
                )
            )
            XCTFail("Expected progress save failure")
        } catch let error as QueueStoreError {
            XCTAssertEqual(error, .persistenceUnavailable)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let verificationStore = SwiftDataQueueStore(container: container)
        let progress = try await verificationStore.loadProgress(itemID: itemID)
        XCTAssertEqual(progress?.title, "原始")
        XCTAssertEqual(progress?.position, 10)
        XCTAssertEqual(progress?.updatedAt, Date(timeIntervalSince1970: 100))
    }

    func testUnavailableStoreReportsPersistenceUnavailable() async throws {
        let failingStore = SwiftDataQueueStore.make(containerProvider: {
            throw ContainerCreationFailure()
        })
        let nilStore = SwiftDataQueueStore(container: nil)
        let item = makeItem(sourceID: "unavailable", title: "不可用")
        let progress = PlaybackProgress(
            itemID: item.id,
            title: item.title,
            position: 10,
            duration: item.duration,
            updatedAt: Date(timeIntervalSince1970: 100)
        )

        for store in [failingStore, nilStore] {
            await assertPersistenceUnavailable {
                _ = try await store.loadQueue()
            }
            await assertPersistenceUnavailable {
                _ = try await store.loadState()
            }
            await assertPersistenceUnavailable {
                try await store.saveQueue([item], currentItemID: item.id)
            }
            await assertPersistenceUnavailable {
                _ = try await store.loadProgress(itemID: item.id)
            }
            await assertPersistenceUnavailable {
                _ = try await store.loadRecentProgress(limit: 5)
            }
            await assertPersistenceUnavailable {
                try await store.saveProgress(progress)
            }
        }
    }

    func testMakeWithContainerProviderUsesProvidedContainer() async throws {
        let container = try makeContainer()
        let store = SwiftDataQueueStore.make(containerProvider: {
            container
        })
        let item = makeItem(sourceID: "provided", title: "提供容器")

        let initialState = try await store.loadState()
        XCTAssertTrue(initialState.items.isEmpty)
        XCTAssertNil(initialState.currentItemID)

        try await store.saveQueue([item], currentItemID: item.id)
        let loaded = try await store.loadState()
        XCTAssertEqual(loaded.items, [item])
        XCTAssertEqual(loaded.currentItemID, item.id)
    }

    private func makeContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "QueueStoreTests-\(UUID().uuidString)",
            schema: SwiftDataQueueStore.schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(
            for: SwiftDataQueueStore.schema,
            configurations: [configuration]
        )
    }

    private func makeItem(
        sourceID: String,
        sourceKind: PlaybackItem.SourceKind = .video,
        title: String,
        author: String? = "示例频道",
        artworkURL: URL? = URL(string: "https://example.invalid/artwork/default"),
        duration: TimeInterval? = 1200
    ) -> PlaybackItem {
        PlaybackItem(
            sourceID: sourceID,
            sourceKind: sourceKind,
            sourceURL: URL(string: "https://example.invalid/watch/\(sourceID)")!,
            title: title,
            author: author,
            artworkURL: artworkURL,
            duration: duration
        )
    }

    private func assertPersistenceUnavailable(
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected persistence unavailable error")
        } catch let error as QueueStoreError {
            XCTAssertEqual(error, .persistenceUnavailable)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
