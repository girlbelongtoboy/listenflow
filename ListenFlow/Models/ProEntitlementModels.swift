import Foundation

enum ProEntitlementState: Equatable, Sendable {
    case unknown
    case free
    case pro
}

struct ProProductInfo: Equatable, Sendable {
    let id: String
    let displayName: String
    let displayPrice: String
}

enum PurchaseOutcome: Equatable, Sendable {
    case purchased
    case cancelled
    case pending
}

enum ProProductLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded(ProProductInfo)
    case failed(PurchaseError)
}

enum ProPurchaseStatus: Equatable, Sendable {
    case idle
    case purchasing
    case pending
    case cancelled
    case failed(PurchaseError)
    case restoring
    case restoreNotFound
    case restored
    case unlocked
}
