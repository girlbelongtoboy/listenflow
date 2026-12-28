import Combine
import Foundation

@MainActor
final class ProEntitlementController: ObservableObject {
    @Published private(set) var entitlement: ProEntitlementState = .unknown
    @Published private(set) var productState: ProProductLoadState = .idle
    @Published private(set) var purchaseStatus: ProPurchaseStatus = .idle

    private let service: any PurchaseProviding
    private var entitlementCancellable: AnyCancellable?
    private var isStarted = false

    init(service: any PurchaseProviding) {
        self.service = service
    }

    var entitlementPublisher: AnyPublisher<ProEntitlementState, Never> {
        $entitlement.eraseToAnyPublisher()
    }

    var isPro: Bool {
        entitlement == .pro
    }

    var isBusy: Bool {
        switch purchaseStatus {
        case .purchasing, .restoring:
            return true
        default:
            return false
        }
    }

    func start() async {
        guard !isStarted else { return }
        isStarted = true
        subscribeToEntitlement()
        await service.startListening()
        if case .idle = productState {
            await loadProduct()
        }
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        service.stopListening()
        entitlementCancellable?.cancel()
        entitlementCancellable = nil
    }

    func loadProductIfNeeded() async {
        guard case .idle = productState else { return }
        await loadProduct()
    }

    func reloadProduct() async {
        await loadProduct()
    }

    func purchasePro() async {
        guard !isBusy else { return }
        purchaseStatus = .purchasing
        do {
            let outcome = try await service.purchasePro()
            switch outcome {
            case .purchased:
                if entitlement == .pro {
                    purchaseStatus = .unlocked
                } else {
                    purchaseStatus = .failed(.verificationFailed)
                }
            case .cancelled:
                purchaseStatus = .cancelled
            case .pending:
                purchaseStatus = .pending
            }
        } catch let error as PurchaseError {
            purchaseStatus = .failed(error)
        } catch {
            purchaseStatus = .failed(.purchaseFailed)
        }
    }

    func restorePurchases() async {
        guard !isBusy else { return }
        purchaseStatus = .restoring
        do {
            try await service.restorePurchases()
            let hasPro = try await service.hasProEntitlement()
            purchaseStatus = hasPro ? .restored : .restoreNotFound
        } catch let error as PurchaseError {
            purchaseStatus = .failed(error)
        } catch {
            purchaseStatus = .failed(.restoreFailed)
        }
    }

    private func subscribeToEntitlement() {
        guard entitlementCancellable == nil else { return }
        entitlementCancellable = service.entitlementPublisher
            .sink { [weak self] state in
                self?.applyEntitlement(state)
            }
    }

    private func loadProduct() async {
        productState = .loading
        do {
            let product = try await service.loadProduct()
            productState = .loaded(product)
        } catch let error as PurchaseError {
            productState = .failed(error)
        } catch {
            productState = .failed(.productLoadFailed)
        }
    }

    private func applyEntitlement(_ state: ProEntitlementState) {
        guard entitlement != state else { return }
        entitlement = state
        switch state {
        case .pro:
            if purchaseStatus != .restoring {
                purchaseStatus = .unlocked
            }
        case .free, .unknown:
            switch purchaseStatus {
            case .unlocked, .restored:
                purchaseStatus = .idle
            default:
                break
            }
        }
    }
}
