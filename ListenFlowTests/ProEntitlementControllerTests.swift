import Combine
import XCTest
@testable import ListenFlow

@MainActor
final class ProEntitlementControllerTests: XCTestCase {
    private let sampleProduct = ProProductInfo(
        id: PurchaseConfiguration.proProductIdentifier,
        displayName: "ListenFlow Pro",
        displayPrice: "¥18.00"
    )

    func testStartLoadsProductAndPublishesVerifiedEntitlement() async {
        let service = InMemoryPurchaseService()
        service.initialEntitlement = .pro
        let controller = ProEntitlementController(service: service)

        await controller.start()

        XCTAssertEqual(controller.entitlement, .pro)
        XCTAssertTrue(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .unlocked)
        XCTAssertEqual(controller.productState, .loaded(sampleProduct))
        XCTAssertEqual(service.startListeningCalls, 1)
        XCTAssertEqual(service.loadProductCalls, 1)
        XCTAssertTrue(service.isListening)

        await controller.start()
        XCTAssertEqual(service.startListeningCalls, 1)
        XCTAssertEqual(service.loadProductCalls, 1)

        controller.stop()
        XCTAssertEqual(service.stopListeningCalls, 1)
        XCTAssertFalse(service.isListening)

        controller.stop()
        XCTAssertEqual(service.stopListeningCalls, 1)
    }

    func testLoadProductFailureShowsFailureAndRetrySucceeds() async {
        let service = InMemoryPurchaseService()
        service.productResult = .failure(.productLoadFailed)
        let controller = ProEntitlementController(service: service)

        await controller.start()

        XCTAssertEqual(controller.productState, .failed(.productLoadFailed))
        XCTAssertEqual(controller.entitlement, .free)
        XCTAssertEqual(service.loadProductCalls, 1)

        service.productResult = .success(sampleProduct)
        await controller.reloadProduct()

        XCTAssertEqual(controller.productState, .loaded(sampleProduct))
        XCTAssertEqual(service.loadProductCalls, 2)
    }

    func testPurchaseSuccessUnlocksImmediately() async {
        let service = InMemoryPurchaseService()
        service.purchaseResult = .success(.purchased)
        let controller = ProEntitlementController(service: service)
        await controller.start()

        await controller.purchasePro()

        XCTAssertEqual(controller.entitlement, .pro)
        XCTAssertTrue(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .unlocked)
        XCTAssertEqual(service.purchaseCalls, 1)
        XCTAssertEqual(service.currentEntitlement, .pro)
    }

    func testPurchaseCancelledDoesNotUnlock() async {
        let service = InMemoryPurchaseService()
        service.purchaseResult = .success(.cancelled)
        let controller = ProEntitlementController(service: service)
        await controller.start()

        await controller.purchasePro()

        XCTAssertEqual(controller.entitlement, .free)
        XCTAssertFalse(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .cancelled)
        XCTAssertEqual(service.purchaseCalls, 1)
    }

    func testPurchasePendingWaitsForUpdateThenUnlocks() async {
        let service = InMemoryPurchaseService()
        service.purchaseResult = .success(.pending)
        let controller = ProEntitlementController(service: service)
        await controller.start()

        await controller.purchasePro()

        XCTAssertEqual(controller.entitlement, .free)
        XCTAssertFalse(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .pending)

        service.emitEntitlementUpdate(.pro)

        XCTAssertEqual(controller.entitlement, .pro)
        XCTAssertTrue(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .unlocked)
    }

    func testPurchaseVerificationFailureDoesNotUnlock() async {
        let service = InMemoryPurchaseService()
        service.purchaseResult = .failure(.verificationFailed)
        let controller = ProEntitlementController(service: service)
        await controller.start()

        await controller.purchasePro()

        XCTAssertEqual(controller.entitlement, .free)
        XCTAssertFalse(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .failed(.verificationFailed))
        XCTAssertEqual(service.currentEntitlement, .free)
    }

    func testRestoreSuccessUnlocksAndReportsRestored() async {
        let service = InMemoryPurchaseService()
        service.restoreGrantsPro = true
        let controller = ProEntitlementController(service: service)
        await controller.start()

        await controller.restorePurchases()

        XCTAssertEqual(controller.entitlement, .pro)
        XCTAssertTrue(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .restored)
        XCTAssertEqual(service.restoreCalls, 1)
        XCTAssertEqual(service.hasProEntitlementCalls, 1)
    }

    func testRestoreFailureDoesNotRevokeExistingProEntitlement() async {
        let service = InMemoryPurchaseService()
        service.initialEntitlement = .pro
        service.restoreError = .restoreFailed
        let controller = ProEntitlementController(service: service)
        await controller.start()

        await controller.restorePurchases()

        XCTAssertEqual(controller.entitlement, .pro)
        XCTAssertTrue(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .failed(.restoreFailed))
        XCTAssertEqual(service.restoreCalls, 1)
    }

    func testRestoreWithoutEntitlementReportsNotFound() async {
        let service = InMemoryPurchaseService()
        service.restoreGrantsPro = false
        let controller = ProEntitlementController(service: service)
        await controller.start()

        await controller.restorePurchases()

        XCTAssertEqual(controller.entitlement, .free)
        XCTAssertFalse(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .restoreNotFound)
        XCTAssertEqual(service.restoreCalls, 1)
        XCTAssertEqual(service.hasProEntitlementCalls, 1)
    }

    func testRevocationUpdateFallsBackToFree() async {
        let service = InMemoryPurchaseService()
        service.initialEntitlement = .pro
        let controller = ProEntitlementController(service: service)
        await controller.start()
        XCTAssertTrue(controller.isPro)

        service.emitEntitlementUpdate(.free)

        XCTAssertEqual(controller.entitlement, .free)
        XCTAssertFalse(controller.isPro)
        XCTAssertEqual(controller.purchaseStatus, .idle)
    }

    func testDuplicateTransactionUpdateDoesNotRepeatUnlock() async {
        let service = InMemoryPurchaseService()
        let controller = ProEntitlementController(service: service)
        var emittedEntitlements: [ProEntitlementState] = []
        let cancellable = controller.entitlementPublisher
            .dropFirst()
            .sink { state in
                emittedEntitlements.append(state)
            }
        defer { cancellable.cancel() }

        await controller.start()
        service.emitEntitlementUpdate(.pro)
        service.emitEntitlementUpdate(.pro)

        XCTAssertEqual(controller.entitlement, .pro)
        XCTAssertEqual(controller.purchaseStatus, .unlocked)
        XCTAssertEqual(emittedEntitlements, [.free, .pro])
        XCTAssertEqual(service.emittedEntitlements, [.free, .pro, .pro])
    }

    func testStopCancelsListenerSubscriptionAndIgnoresFurtherUpdates() async {
        let service = InMemoryPurchaseService()
        let controller = ProEntitlementController(service: service)
        await controller.start()
        XCTAssertTrue(service.isListening)

        controller.stop()
        service.emitEntitlementUpdate(.pro)

        XCTAssertFalse(service.isListening)
        XCTAssertEqual(service.stopListeningCalls, 1)
        XCTAssertEqual(controller.entitlement, .free)
        XCTAssertFalse(controller.isPro)
    }
}
