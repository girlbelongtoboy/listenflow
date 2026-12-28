import Combine
import Foundation

@MainActor
final class PlaceholderPurchaseService: PurchaseProviding {
    private let stateSubject = CurrentValueSubject<ProEntitlementState, Never>(.unknown)

    var entitlementPublisher: AnyPublisher<ProEntitlementState, Never> {
        stateSubject.eraseToAnyPublisher()
    }

    func startListening() async {
        guard stateSubject.value != .free else { return }
        stateSubject.send(.free)
    }

    func stopListening() {}

    func loadProduct() async throws -> ProProductInfo {
        throw PurchaseError.storeNotConfigured
    }

    func purchasePro() async throws -> PurchaseOutcome {
        throw PurchaseError.storeNotConfigured
    }

    func hasProEntitlement() async throws -> Bool {
        throw PurchaseError.storeNotConfigured
    }

    func restorePurchases() async throws {
        throw PurchaseError.storeNotConfigured
    }
}
