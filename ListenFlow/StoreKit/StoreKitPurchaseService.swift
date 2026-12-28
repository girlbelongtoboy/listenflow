import Combine
import Foundation
import StoreKit

private final class PurchaseListenerHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func setTask(_ task: Task<Void, Never>) {
        lock.lock()
        let previous = self.task
        self.task = task
        lock.unlock()
        previous?.cancel()
    }

    func cancel() {
        lock.lock()
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
    }

    deinit {
        cancel()
    }
}

@MainActor
final class StoreKitPurchaseService: PurchaseProviding {
    private let stateSubject = CurrentValueSubject<ProEntitlementState, Never>(.unknown)
    private var cachedProduct: Product?
    private var listenerHandle: PurchaseListenerHandle?

    var entitlementPublisher: AnyPublisher<ProEntitlementState, Never> {
        stateSubject.eraseToAnyPublisher()
    }

    func startListening() async {
        if listenerHandle == nil {
            let handle = PurchaseListenerHandle()
            listenerHandle = handle
            let task = Task { @MainActor [weak self] in
                for await update in Transaction.updates {
                    guard !Task.isCancelled else { break }
                    guard let self = self else { break }
                    await self.handleTransactionUpdate(update)
                }
            }
            handle.setTask(task)
        }
        await refreshEntitlement()
    }

    func stopListening() {
        listenerHandle?.cancel()
        listenerHandle = nil
    }

    func loadProduct() async throws -> ProProductInfo {
        do {
            let products = try await Product.products(
                for: [PurchaseConfiguration.proProductIdentifier]
            )
            guard let product = products.first(where: {
                $0.id == PurchaseConfiguration.proProductIdentifier
            }) else {
                throw PurchaseError.productUnavailable
            }
            cachedProduct = product
            return ProProductInfo(
                id: product.id,
                displayName: product.displayName,
                displayPrice: product.displayPrice
            )
        } catch let error as PurchaseError {
            throw error
        } catch {
            throw PurchaseError.productLoadFailed
        }
    }

    func purchasePro() async throws -> PurchaseOutcome {
        let product: Product
        if let cachedProduct = cachedProduct {
            product = cachedProduct
        } else {
            _ = try await loadProduct()
            guard let loadedProduct = cachedProduct else {
                throw PurchaseError.productUnavailable
            }
            product = loadedProduct
        }

        let result: Product.PurchaseResult
        do {
            result = try await product.purchase()
        } catch {
            throw PurchaseError.purchaseFailed
        }

        switch result {
        case .success(let verification):
            switch verification {
            case .verified(let transaction):
                guard transaction.productID == PurchaseConfiguration.proProductIdentifier else {
                    throw PurchaseError.purchaseFailed
                }
                await transaction.finish()
                await refreshEntitlement()
                guard stateSubject.value == .pro else {
                    throw PurchaseError.verificationFailed
                }
                return .purchased
            case .unverified:
                throw PurchaseError.verificationFailed
            }
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            throw PurchaseError.purchaseFailed
        }
    }

    func hasProEntitlement() async throws -> Bool {
        await refreshEntitlement()
        return stateSubject.value == .pro
    }

    func restorePurchases() async throws {
        do {
            try await AppStore.sync()
        } catch {
            throw PurchaseError.restoreFailed
        }
        await refreshEntitlement()
    }

    private func handleTransactionUpdate(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else { return }
        guard transaction.productID == PurchaseConfiguration.proProductIdentifier else { return }
        await transaction.finish()
        await refreshEntitlement()
    }

    private func refreshEntitlement() async {
        var hasVerifiedPro = false
        let now = Date()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard transaction.productID == PurchaseConfiguration.proProductIdentifier else {
                continue
            }
            guard transaction.revocationDate == nil else { continue }
            if let expirationDate = transaction.expirationDate, expirationDate <= now {
                continue
            }
            hasVerifiedPro = true
        }
        publishEntitlement(hasVerifiedPro ? .pro : .free)
    }

    private func publishEntitlement(_ state: ProEntitlementState) {
        guard stateSubject.value != state else { return }
        stateSubject.send(state)
    }
}
