import Foundation

enum PurchaseConfiguration {
    static let proProductIdentifier = "com.placeholder.listenflow.pro.lifetime"
}

protocol PurchaseProviding: Sendable {
    func hasProEntitlement() async throws -> Bool
    func restorePurchases() async throws
}

enum PurchaseError: Error, Equatable, Sendable {
    case storeNotConfigured
}
