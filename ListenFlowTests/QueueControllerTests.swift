import Combine
import XCTest
@testable import ListenFlow

@MainActor
final class QueueControllerTests: XCTestCase {
    private var fixtureItems: [PlaybackItem] {
        SimulationFixtures.firstPage.items + SimulationFixtures.secondPage.items
    }

    func testRestoreLoadsQueueCurrentAndRecentWithoutWriting() async {
        let items = fixtureItems
        let storedItems = Array(items.prefix(3))
        let progressOne = PlaybackProgress(
            itemID: items[0].id,
            title: items[0].title,
            position: 10,
            duration: 100,
            updatedAt: Date(timeIntervalSince1970: 200)
        )
        let progressTwo = PlaybackProgress(
            itemID: items[1].id,
            title: items[1].title,
            position: 20,
            duration: 100,
            updatedAt: Date(timeIntervalSince1970: 300)
        )
        let progressThree = PlaybackProgress(
            itemID: items[2].id,
            title: items[2].title,
            position: 30,
            duration: 100,
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: storedItems, currentItemID: items[1].id),
            progress: [progressOne, progressTwo, progressThree]
        )
        let controller = makeQueueController(store: store)

        await controller.restore()

        XCTAssertEqual(controller.queue, storedItems)
        XCTAssertEqual(controller.currentItemID, items[1].id)
        XCTAssertEqual(controller.recentProgress, [progressTwo, progressOne, progressThree])
        XCTAssertFalse(controller.isPro)
        XCTAssertNil(controller.notice)
        XCTAssertFalse(controller.isRestoring)
        XCTAssertFalse(controller.canAddMoreToQueue)
        XCTAssertTrue(controller.contains(items[0].id))
        XCTAssertFalse(controller.contains(items[3].id))
        XCTAssertEqual(store.loadStateCalls, 1)
        XCTAssertEqual(store.loadRecentProgressCalls, 1)
        XCTAssertEqual(store.loadProgressCalls, 0)
        XCTAssertEqual(store.startedQueueSaves, 0)
        XCTAssertEqual(store.startedProgressSaves, 0)

        await controller.restore()
        XCTAssertEqual(store.loadStateCalls, 1)
        XCTAssertEqual(store.loadRecentProgressCalls, 1)
    }

    func testRestoreEmptyStoreDoesNotSeedQueue() async {
        let store = InMemoryQueueStore()
        let controller = makeQueueController(store: store)

        await controller.restore()

        XCTAssertTrue(controller.queue.isEmpty)
        XCTAssertNil(controller.currentItemID)
        XCTAssertTrue(controller.recentProgress.isEmpty)
        XCTAssertNil(controller.notice)
        XCTAssertTrue(controller.canAddMoreToQueue)
        XCTAssertEqual(store.loadStateCalls, 1)
        XCTAssertEqual(store.startedQueueSaves, 0)
        XCTAssertEqual(store.startedProgressSaves, 0)
    }

    func testRestoreValidatesCurrentItemMembership() async {
        let items = fixtureItems
        let store = InMemoryQueueStore(
            state: QueuePersistedState(
                items: [items[0], items[1]],
                currentItemID: UUID()
            )
        )
        let controller = makeQueueController(store: store)

        await controller.restore()

        XCTAssertEqual(controller.queue, [items[0], items[1]])
        XCTAssertNil(controller.currentItemID)
        XCTAssertEqual(store.startedQueueSaves, 0)
    }

    func testRestoreFailureFallsBackToEmptyWithPersistenceNotice() async {
        let items = fixtureItems
        let stateStore = InMemoryQueueStore(
            state: QueuePersistedState(items: [items[0]], currentItemID: items[0].id)
        )
        stateStore.loadStateError = .persistenceUnavailable
        let stateController = makeQueueController(store: stateStore)

        await stateController.restore()

        XCTAssertTrue(stateController.queue.isEmpty)
        XCTAssertNil(stateController.currentItemID)
        XCTAssertTrue(stateController.recentProgress.isEmpty)
        XCTAssertEqual(stateController.notice, "本地存储暂不可用，队列与进度可能无法保存")
        XCTAssertEqual(stateStore.loadStateCalls, 1)
        XCTAssertEqual(stateStore.loadRecentProgressCalls, 0)
        XCTAssertEqual(stateStore.startedQueueSaves, 0)
        XCTAssertEqual(stateStore.startedProgressSaves, 0)

        await stateController.restore()
        XCTAssertEqual(stateStore.loadStateCalls, 1)

        let recentStore = InMemoryQueueStore(
            state: QueuePersistedState(items: [items[0]], currentItemID: items[0].id)
        )
        recentStore.loadRecentProgressError = .persistenceUnavailable
        let recentController = makeQueueController(store: recentStore)

        await recentController.restore()

        XCTAssertTrue(recentController.queue.isEmpty)
        XCTAssertNil(recentController.currentItemID)
        XCTAssertTrue(recentController.recentProgress.isEmpty)
        XCTAssertEqual(recentController.notice, "本地存储暂不可用，队列与进度可能无法保存")
        XCTAssertEqual(recentStore.loadStateCalls, 1)
        XCTAssertEqual(recentStore.loadRecentProgressCalls, 1)
        XCTAssertEqual(recentStore.startedQueueSaves, 0)
    }

    func testFreeQueueAllowsThreeItemsAndRejectsFourthWithNotice() async {
        let items = fixtureItems
        let store = InMemoryQueueStore()
        let controller = makeQueueController(store: store)
        await controller.restore()

        for index in 0..<3 {
            controller.addToQueue(items[index])
            XCTAssertNil(controller.notice)
        }
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(controller.queue.map(\.id), items.prefix(3).map(\.id))
        XCTAssertFalse(controller.canAddMoreToQueue)
        XCTAssertEqual(store.savedQueues.count, 3)
        XCTAssertEqual(store.storedState.items.map(\.id), items.prefix(3).map(\.id))

        controller.addToQueue(items[3])
        XCTAssertEqual(controller.queue.count, 3)
        XCTAssertEqual(controller.notice, "免费版队列最多 3 条，解锁 Pro 可添加更多")
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 3)

        controller.removeFromQueue(at: IndexSet(integer: 0))
        XCTAssertEqual(controller.queue.map(\.id), [items[1].id, items[2].id])
        XCTAssertNil(controller.notice)
        await controller.awaitPendingQueueWrites()
        XCTAssertTrue(controller.canAddMoreToQueue)
        XCTAssertEqual(store.startedQueueSaves, 4)

        controller.addToQueue(items[3])
        XCTAssertEqual(controller.queue.map(\.id), [items[1].id, items[2].id, items[3].id])
        XCTAssertNil(controller.notice)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 5)
        XCTAssertEqual(
            store.storedState.items.map(\.id),
            [items[1].id, items[2].id, items[3].id]
        )
    }

    func testDuplicateAddIsRejectedBeforeQuotaCheck() async {
        let items = fixtureItems
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: Array(items.prefix(3)), currentItemID: nil)
        )
        let entitlement = CurrentValueSubject<ProEntitlementState, Never>(.free)
        let controller = QueueController(
            store: store,
            entitlementPublisher: entitlement.eraseToAnyPublisher()
        )
        await controller.restore()

        controller.addToQueue(items[0])
        XCTAssertEqual(controller.queue.count, 3)
        XCTAssertEqual(controller.notice, "该内容已在队列中")
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 0)

        controller.addToQueue(items[3])
        XCTAssertEqual(controller.notice, "免费版队列最多 3 条，解锁 Pro 可添加更多")
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 0)

        controller.clearNotice()
        XCTAssertNil(controller.notice)

        entitlement.send(.pro)
        XCTAssertTrue(controller.isPro)
        controller.clearNotice()
        controller.addToQueue(items[0])
        XCTAssertEqual(controller.notice, "该内容已在队列中")
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 0)
    }

    func testProEntitlementAllowsMoreThanThreeItemsWithoutPersistingPro() async {
        let items = fixtureItems
        let store = InMemoryQueueStore()
        let entitlement = CurrentValueSubject<ProEntitlementState, Never>(.free)
        let unlocked = QueueController(
            store: store,
            entitlementPublisher: entitlement.eraseToAnyPublisher()
        )
        await unlocked.restore()

        for item in items.prefix(3) {
            unlocked.addToQueue(item)
        }
        await unlocked.awaitPendingQueueWrites()
        XCTAssertFalse(unlocked.canAddMoreToQueue)

        entitlement.send(.pro)
        XCTAssertTrue(unlocked.isPro)
        XCTAssertEqual(unlocked.entitlementState, .pro)
        XCTAssertTrue(unlocked.canAddMoreToQueue)
        unlocked.addToQueue(items[3])
        XCTAssertEqual(unlocked.queue.count, 4)
        XCTAssertEqual(unlocked.queue, items)
        await unlocked.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.items, items)
        XCTAssertEqual(store.startedQueueSaves, 4)

        let coldController = makeQueueController(store: store)
        await coldController.restore()
        XCTAssertEqual(coldController.queue, items)
        XCTAssertFalse(coldController.isPro)
        XCTAssertFalse(coldController.canAddMoreToQueue)
        XCTAssertEqual(store.startedQueueSaves, 4)

        let restoreStore = InMemoryQueueStore()
        let restoredEntitlement = CurrentValueSubject<ProEntitlementState, Never>(.free)
        let restored = QueueController(
            store: restoreStore,
            entitlementPublisher: restoredEntitlement.eraseToAnyPublisher()
        )
        restoredEntitlement.send(.pro)
        XCTAssertTrue(restored.isPro)
        for item in items {
            restored.addToQueue(item)
        }
        await restored.awaitPendingQueueWrites()
        XCTAssertEqual(restored.queue, items)
        XCTAssertEqual(restoreStore.storedState.items, items)
    }

    func testQueueRemoveMoveAndInvalidEditsPersistInOrder() async {
        let items = fixtureItems
        let initial = [items[0], items[1], items[2]]
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: initial, currentItemID: nil)
        )
        let controller = makeQueueController(store: store)
        await controller.restore()

        controller.moveQueue(from: IndexSet(integer: 0), to: 3)
        XCTAssertEqual(
            controller.queue.map(\.id),
            [items[1].id, items[2].id, items[0].id]
        )
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(
            store.savedQueues.last?.items.map(\.id),
            [items[1].id, items[2].id, items[0].id]
        )
        XCTAssertEqual(store.startedQueueSaves, 1)

        controller.moveQueue(from: IndexSet(integer: 0), to: 0)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 1)

        controller.removeFromQueue(at: IndexSet(integer: 1))
        XCTAssertEqual(
            controller.queue.map(\.id),
            [items[1].id, items[0].id]
        )
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(
            store.savedQueues.last?.items.map(\.id),
            [items[1].id, items[0].id]
        )
        XCTAssertEqual(store.startedQueueSaves, 2)

        controller.removeFromQueue(at: IndexSet(integer: 9))
        controller.moveQueue(from: IndexSet(integersIn: 7...8), to: 0)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(
            controller.queue.map(\.id),
            [items[1].id, items[0].id]
        )
        XCTAssertEqual(store.startedQueueSaves, 2)
    }

    func testRemovingCurrentSelectsNextThenPreviousOrNil() async {
        let items = fixtureItems
        let three = [items[0], items[1], items[2]]

        let nextStore = InMemoryQueueStore(
            state: QueuePersistedState(items: three, currentItemID: items[1].id)
        )
        let nextController = makeQueueController(store: nextStore)
        await nextController.restore()
        nextController.removeFromQueue(at: IndexSet(integer: 1))
        XCTAssertEqual(nextController.queue.map(\.id), [items[0].id, items[2].id])
        XCTAssertEqual(nextController.currentItemID, items[2].id)
        await nextController.awaitPendingQueueWrites()
        XCTAssertEqual(nextStore.storedState.currentItemID, items[2].id)

        let previousStore = InMemoryQueueStore(
            state: QueuePersistedState(items: three, currentItemID: items[1].id)
        )
        let previousController = makeQueueController(store: previousStore)
        await previousController.restore()
        previousController.removeFromQueue(at: IndexSet(integersIn: 1...2))
        XCTAssertEqual(previousController.queue.map(\.id), [items[0].id])
        XCTAssertEqual(previousController.currentItemID, items[0].id)
        await previousController.awaitPendingQueueWrites()
        XCTAssertEqual(previousStore.storedState.currentItemID, items[0].id)

        let lastStore = InMemoryQueueStore(
            state: QueuePersistedState(items: three, currentItemID: items[2].id)
        )
        let lastController = makeQueueController(store: lastStore)
        await lastController.restore()
        lastController.removeFromQueue(at: IndexSet(integer: 2))
        XCTAssertEqual(lastController.currentItemID, items[1].id)

        let otherStore = InMemoryQueueStore(
            state: QueuePersistedState(items: three, currentItemID: items[1].id)
        )
        let otherController = makeQueueController(store: otherStore)
        await otherController.restore()
        otherController.removeFromQueue(at: IndexSet(integer: 0))
        XCTAssertEqual(otherController.currentItemID, items[1].id)

        let allStore = InMemoryQueueStore(
            state: QueuePersistedState(items: three, currentItemID: items[0].id)
        )
        let allController = makeQueueController(store: allStore)
        await allController.restore()
        allController.removeFromQueue(at: IndexSet(integersIn: 0..<3))
        XCTAssertTrue(allController.queue.isEmpty)
        XCTAssertNil(allController.currentItemID)
        await allController.awaitPendingQueueWrites()
        XCTAssertTrue(allStore.storedState.items.isEmpty)
        XCTAssertNil(allStore.storedState.currentItemID)
    }

    func testSetCurrentItemIDValidatesMembershipAndPersistsOnChange() async {
        let items = fixtureItems
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: [items[0], items[1]], currentItemID: nil)
        )
        let controller = makeQueueController(store: store)
        await controller.restore()

        controller.setCurrentItemID(UUID())
        XCTAssertNil(controller.currentItemID)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 0)

        controller.setCurrentItemID(items[0].id)
        XCTAssertEqual(controller.currentItemID, items[0].id)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 1)
        XCTAssertEqual(store.storedState.currentItemID, items[0].id)

        controller.setCurrentItemID(items[0].id)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 1)

        controller.setCurrentItemID(nil)
        XCTAssertNil(controller.currentItemID)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 2)
        XCTAssertNil(store.storedState.currentItemID)

        controller.setCurrentItemID(items[3].id)
        XCTAssertNil(controller.currentItemID)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 2)

        controller.setCurrentItemID(items[1].id)
        XCTAssertEqual(controller.currentItemID, items[1].id)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 3)
        XCTAssertEqual(store.storedState.currentItemID, items[1].id)
    }

    func testQueuePersistenceFailureShowsNoticeAndAllowsRetry() async {
        let items = fixtureItems
        let store = InMemoryQueueStore()
        store.saveQueueError = .persistenceUnavailable
        let controller = makeQueueController(store: store)
        await controller.restore()

        controller.addToQueue(items[0])
        XCTAssertEqual(controller.queue, [items[0]])
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(controller.notice, "本地存储暂不可用，队列与进度可能无法保存")
        XCTAssertTrue(store.savedQueues.isEmpty)

        controller.clearNotice()
        store.saveQueueError = nil
        controller.addToQueue(items[1])
        XCTAssertNil(controller.notice)
        await controller.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.items, [items[0], items[1]])
        XCTAssertEqual(store.savedQueues.count, 1)
        XCTAssertNil(controller.notice)
    }

    func testQueueWritesAreSerializedInOrder() async {
        let items = fixtureItems
        let store = InMemoryQueueStore()
        store.holdQueueSaves = true
        let controller = makeQueueController(store: store)
        await controller.restore()

        controller.addToQueue(items[0])
        controller.addToQueue(items[1])
        controller.removeFromQueue(at: IndexSet(integer: 0))

        await waitUntil {
            store.startedQueueSaves == 1
        }
        XCTAssertEqual(store.startedQueueSaves, 1)
        XCTAssertTrue(store.savedQueues.isEmpty)

        store.releaseQueueSaves()
        await controller.awaitPendingQueueWrites()

        XCTAssertEqual(store.startedQueueSaves, 3)
        XCTAssertEqual(
            store.savedQueues.map(\.items),
            [[items[0]], [items[0], items[1]], [items[1]]]
        )
        XCTAssertEqual(store.savedQueues.map(\.currentItemID), [nil, nil, nil])
        XCTAssertEqual(store.storedState.items, [items[1]])
    }

    func testRecentProgressReplaceSortAndLimit() {
        let controller = makeQueueController(store: InMemoryQueueStore())
        let base = Date(timeIntervalSince1970: 10_000)

        for index in 0..<25 {
            controller.applyRecentProgress(
                PlaybackProgress(
                    itemID: UUID(),
                    title: "Item \(index)",
                    position: Double(index),
                    duration: 100,
                    updatedAt: base.addingTimeInterval(Double(index))
                )
            )
        }

        XCTAssertEqual(controller.recentProgress.count, QueueController.recentProgressLimit)
        XCTAssertEqual(controller.recentProgress.count, 20)
        XCTAssertEqual(controller.recentProgress.first?.title, "Item 24")
        XCTAssertEqual(controller.recentProgress.last?.title, "Item 5")

        guard let existing = controller.recentProgress.first(where: { $0.title == "Item 10" }) else {
            XCTFail("Expected existing recent progress")
            return
        }
        controller.applyRecentProgress(
            PlaybackProgress(
                itemID: existing.itemID,
                title: "Item 10 更新",
                position: 50,
                duration: 100,
                updatedAt: base.addingTimeInterval(100)
            )
        )
        XCTAssertEqual(controller.recentProgress.count, 20)
        XCTAssertEqual(controller.recentProgress.first?.title, "Item 10 更新")
        XCTAssertEqual(
            controller.recentProgress.filter { $0.itemID == existing.itemID }.count,
            1
        )

        controller.applyRecentProgress(
            PlaybackProgress(
                itemID: existing.itemID,
                title: "Item 10 旧",
                position: 51,
                duration: 100,
                updatedAt: base.addingTimeInterval(1)
            )
        )
        XCTAssertEqual(controller.recentProgress.count, 20)
        XCTAssertEqual(controller.recentProgress.last?.title, "Item 10 旧")
        XCTAssertEqual(
            controller.recentProgress.filter { $0.itemID == existing.itemID }.count,
            1
        )
    }

    func testProAccessPolicyBoundary() {
        let policy = ProAccessPolicy()

        XCTAssertEqual(ProAccessPolicy.freeQueueLimit, 3)
        XCTAssertTrue(policy.canAdd(currentCount: 0, isPro: false))
        XCTAssertTrue(policy.canAdd(currentCount: 2, isPro: false))
        XCTAssertFalse(policy.canAdd(currentCount: 3, isPro: false))
        XCTAssertFalse(policy.canAdd(currentCount: 5, isPro: false))
        XCTAssertTrue(policy.canAdd(currentCount: 3, isPro: true))
        XCTAssertTrue(policy.canAdd(currentCount: 100, isPro: true))
    }

    func testReportPlaybackFailureSetsNotice() {
        let controller = makeQueueController(store: InMemoryQueueStore())

        controller.reportPlaybackFailure("播放准备失败，请稍后重试")
        XCTAssertEqual(controller.notice, "播放准备失败，请稍后重试")

        controller.clearNotice()
        XCTAssertNil(controller.notice)
    }

    private func makeQueueController(store: InMemoryQueueStore) -> QueueController {
        QueueController(
            store: store,
            entitlementPublisher: Just<ProEntitlementState>(.free).eraseToAnyPublisher()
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
