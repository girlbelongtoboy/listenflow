import Combine
import Foundation

enum PurchaseConfiguration {
    static let proProductIdentifier = "com.placeholder.listenflow.pro.lifetime"
}

@MainActor
protocol PurchaseProviding: AnyObject {
    var entitlementPublisher: AnyPublisher<ProEntitlementState, Never> { get }

    func startListening() async
    func stopListening()

    func loadProduct() async throws -> ProProductInfo
    func purchasePro() async throws -> PurchaseOutcome
    func hasProEntitlement() async throws -> Bool
    func restorePurchases() async throws
}

enum PurchaseError: Error, Equatable, Sendable {
    case storeNotConfigured
    case productLoadFailed
    case productUnavailable
    case purchaseFailed
    case verificationFailed
    case restoreFailed
}
