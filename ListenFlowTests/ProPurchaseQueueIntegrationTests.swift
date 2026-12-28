import Combine
import XCTest
@testable import ListenFlow

@MainActor
final class ProPurchaseQueueIntegrationTests: XCTestCase {
    func testFreeLimitThreeAndPurchaseUnlockRefreshesQueueImmediately() async {
        let items = makeItems(count: 5)
        let store = InMemoryQueueStore()
        let service = InMemoryPurchaseService()
        let controller = ProEntitlementController(service: service)
        let queueController = QueueController(
            store: store,
            entitlementPublisher: controller.entitlementPublisher
        )
        await controller.start()
        await queueController.restore()

        for item in items.prefix(3) {
            queueController.addToQueue(item)
        }
        await queueController.awaitPendingQueueWrites()

        XCTAssertEqual(queueController.queue.count, 3)
        XCTAssertFalse(queueController.isPro)
        XCTAssertFalse(queueController.canAddMoreToQueue)

        queueController.addToQueue(items[3])
        XCTAssertEqual(queueController.queue.count, 3)
        XCTAssertEqual(queueController.notice, "免费版队列最多 3 条，解锁 Pro 可添加更多")

        service.purchaseResult = .success(.purchased)
        await controller.purchasePro()

        XCTAssertEqual(controller.purchaseStatus, .unlocked)
        XCTAssertTrue(controller.isPro)
        XCTAssertTrue(queueController.isPro)
        XCTAssertTrue(queueController.canAddMoreToQueue)

        queueController.addToQueue(items[3])
        XCTAssertEqual(queueController.queue.count, 4)
        XCTAssertNil(queueController.notice)
        await queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.items.count, 4)
    }

    func testRestoreSuccessRefreshesQueueLimitImmediately() async {
        let items = makeItems(count: 4)
        let store = InMemoryQueueStore()
        let service = InMemoryPurchaseService()
        service.restoreGrantsPro = true
        let controller = ProEntitlementController(service: service)
        let queueController = QueueController(
            store: store,
            entitlementPublisher: controller.entitlementPublisher
        )
        await controller.start()
        await queueController.restore()

        for item in items.prefix(3) {
            queueController.addToQueue(item)
        }
        await queueController.awaitPendingQueueWrites()
        XCTAssertFalse(queueController.canAddMoreToQueue)

        await controller.restorePurchases()

        XCTAssertEqual(controller.purchaseStatus, .restored)
        XCTAssertTrue(queueController.isPro)
        XCTAssertTrue(queueController.canAddMoreToQueue)
        queueController.addToQueue(items[3])
        XCTAssertEqual(queueController.queue.count, 4)
        XCTAssertNil(queueController.notice)
    }

    func testPendingPurchaseLaterVerifiedUpdateRefreshesQueueLimit() async {
        let items = makeItems(count: 4)
        let store = InMemoryQueueStore()
        let service = InMemoryPurchaseService()
        service.purchaseResult = .success(.pending)
        let controller = ProEntitlementController(service: service)
        let queueController = QueueController(
            store: store,
            entitlementPublisher: controller.entitlementPublisher
        )
        await controller.start()
        await queueController.restore()

        for item in items.prefix(3) {
            queueController.addToQueue(item)
        }
        await queueController.awaitPendingQueueWrites()

        await controller.purchasePro()
        XCTAssertEqual(controller.purchaseStatus, .pending)
        XCTAssertFalse(queueController.isPro)
        XCTAssertFalse(queueController.canAddMoreToQueue)

        service.emitEntitlementUpdate(.pro)

        XCTAssertEqual(controller.purchaseStatus, .unlocked)
        XCTAssertTrue(queueController.isPro)
        XCTAssertTrue(queueController.canAddMoreToQueue)
        queueController.addToQueue(items[3])
        XCTAssertEqual(queueController.queue.count, 4)
    }

    func testCurrentEntitlementsUnlockAtStartupAllowsMoreThanThree() async {
        let items = makeItems(count: 5)
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: Array(items.prefix(4)), currentItemID: nil)
        )
        let service = InMemoryPurchaseService()
        service.initialEntitlement = .pro
        let controller = ProEntitlementController(service: service)
        let queueController = QueueController(
            store: store,
            entitlementPublisher: controller.entitlementPublisher
        )
        await queueController.restore()
        await controller.start()

        XCTAssertTrue(controller.isPro)
        XCTAssertTrue(queueController.isPro)
        XCTAssertEqual(queueController.queue.count, 4)
        XCTAssertTrue(queueController.canAddMoreToQueue)

        queueController.addToQueue(items[4])
        XCTAssertEqual(queueController.queue.count, 5)
        await queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.items.count, 5)
    }

    func testPersistedQueueOverThreeIsPreservedWhenEntitlementFree() async {
        let items = makeItems(count: 6)
        let initial = Array(items.prefix(5))
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: initial, currentItemID: nil)
        )
        let service = InMemoryPurchaseService()
        service.initialEntitlement = .free
        let controller = ProEntitlementController(service: service)
        let queueController = QueueController(
            store: store,
            entitlementPublisher: controller.entitlementPublisher
        )
        await queueController.restore()
        await controller.start()

        XCTAssertEqual(queueController.queue, initial)
        XCTAssertFalse(queueController.isPro)
        XCTAssertFalse(queueController.canAddMoreToQueue)
        XCTAssertEqual(store.startedQueueSaves, 0)

        queueController.addToQueue(items[5])
        XCTAssertEqual(queueController.queue, initial)
        XCTAssertEqual(queueController.notice, "免费版队列最多 3 条，解锁 Pro 可添加更多")
        await queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.startedQueueSaves, 0)
        XCTAssertEqual(store.storedState.items, initial)
    }

    func testRevocationFallsBackToFreeWithoutDeletingPersistedQueue() async {
        let items = makeItems(count: 7)
        let initial = Array(items.prefix(5))
        let store = InMemoryQueueStore(
            state: QueuePersistedState(items: initial, currentItemID: nil)
        )
        let service = InMemoryPurchaseService()
        service.initialEntitlement = .pro
        let controller = ProEntitlementController(service: service)
        let queueController = QueueController(
            store: store,
            entitlementPublisher: controller.entitlementPublisher
        )
        await queueController.restore()
        await controller.start()

        XCTAssertTrue(queueController.isPro)
        XCTAssertEqual(queueController.queue, initial)
        queueController.addToQueue(items[5])
        XCTAssertEqual(queueController.queue.count, 6)
        await queueController.awaitPendingQueueWrites()

        service.emitEntitlementUpdate(.free)

        XCTAssertFalse(controller.isPro)
        XCTAssertFalse(queueController.isPro)
        XCTAssertEqual(queueController.entitlementState, .free)
        XCTAssertEqual(queueController.queue.count, 6)
        XCTAssertFalse(queueController.canAddMoreToQueue)

        queueController.addToQueue(items[6])
        XCTAssertEqual(queueController.queue.count, 6)
        XCTAssertEqual(queueController.notice, "免费版队列最多 3 条，解锁 Pro 可添加更多")
        await queueController.awaitPendingQueueWrites()
        XCTAssertEqual(store.storedState.items.count, 6)
    }

    private func makeItems(count: Int) -> [PlaybackItem] {
        (0..<count).map { index in
            PlaybackItem(
                sourceID: "stage6-item-\(index)",
                sourceKind: .video,
                sourceURL: URL(string: "https://example.invalid/watch/stage6-\(index)")!,
                title: "Stage 6 Item \(index)",
                duration: 120
            )
        }
    }
}
