import Foundation

struct ProAccessPolicy: Equatable, Sendable {
    static let freeQueueLimit = 3

    func canAdd(currentCount: Int, isPro: Bool) -> Bool {
        isPro || currentCount < Self.freeQueueLimit
    }
}
