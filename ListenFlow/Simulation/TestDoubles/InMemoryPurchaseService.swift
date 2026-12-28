import Combine
import Foundation

@MainActor
final class InMemoryPurchaseService: PurchaseProviding {
    private let stateSubject = CurrentValueSubject<ProEntitlementState, Never>(.unknown)

    var initialEntitlement: ProEntitlementState = .free
    var productResult: Result<ProProductInfo, PurchaseError> = .success(
        ProProductInfo(
            id: PurchaseConfiguration.proProductIdentifier,
            displayName: "ListenFlow Pro",
            displayPrice: "¥18.00"
        )
    )
    var purchaseResult: Result<PurchaseOutcome, PurchaseError> = .success(.purchased)
    var restoreError: PurchaseError?
    var restoreGrantsPro = true
    var hasEntitlementError: PurchaseError?

    private(set) var currentEntitlement: ProEntitlementState = .unknown
    private(set) var isListening = false
    private(set) var startListeningCalls = 0
    private(set) var stopListeningCalls = 0
    private(set) var loadProductCalls = 0
    private(set) var purchaseCalls = 0
    private(set) var restoreCalls = 0
    private(set) var hasProEntitlementCalls = 0
    private(set) var emittedEntitlements: [ProEntitlementState] = []

    var entitlementPublisher: AnyPublisher<ProEntitlementState, Never> {
        stateSubject.eraseToAnyPublisher()
    }

    func startListening() async {
        startListeningCalls += 1
        guard !isListening else { return }
        isListening = true
        publishEntitlement(initialEntitlement)
    }

    func stopListening() {
        guard isListening else { return }
        isListening = false
        stopListeningCalls += 1
    }

    func loadProduct() async throws -> ProProductInfo {
        loadProductCalls += 1
        return try productResult.get()
    }

    func purchasePro() async throws -> PurchaseOutcome {
        purchaseCalls += 1
        let outcome = try purchaseResult.get()
        if outcome == .purchased {
            publishEntitlement(.pro)
        }
        return outcome
    }

    func hasProEntitlement() async throws -> Bool {
        hasProEntitlementCalls += 1
        if let error = hasEntitlementError {
            throw error
        }
        return currentEntitlement == .pro
    }

    func restorePurchases() async throws {
        restoreCalls += 1
        if let error = restoreError {
            throw error
        }
        if restoreGrantsPro {
            publishEntitlement(.pro)
        }
    }

    func emitEntitlementUpdate(_ state: ProEntitlementState) {
        guard isListening else { return }
        publishEntitlement(state)
    }

    private func publishEntitlement(_ state: ProEntitlementState) {
        currentEntitlement = state
        emittedEntitlements.append(state)
        stateSubject.send(state)
    }
}
