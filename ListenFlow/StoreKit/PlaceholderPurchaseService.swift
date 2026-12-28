import Foundation

struct PlaceholderPurchaseService: PurchaseProviding {
    func hasProEntitlement() async throws -> Bool {
        throw PurchaseError.storeNotConfigured
    }

    func restorePurchases() async throws {
        throw PurchaseError.storeNotConfigured
    }
}
