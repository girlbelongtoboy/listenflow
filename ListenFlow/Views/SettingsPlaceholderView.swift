import SwiftUI

@MainActor
struct SettingsPlaceholderView: View {
    @EnvironmentObject private var proEntitlementController: ProEntitlementController

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    if proEntitlementController.entitlement == .unknown {
                        ProgressView()
                    }
                    Text(statusTitle)
                }
                if proEntitlementController.entitlement == .free {
                    Text("免费版队列最多 3 条")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("当前状态")
            }

            Section {
                productContent

                Button("解锁 Pro") {
                    Task { @MainActor in
                        await proEntitlementController.purchasePro()
                    }
                }
                .disabled(!canPurchase)

                Button("恢复购买") {
                    Task { @MainActor in
                        await proEntitlementController.restorePurchases()
                    }
                }
                .disabled(proEntitlementController.isBusy)

                if let message = purchaseMessage {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Pro")
            }

            Section {
                Text("购买由 App Store 处理，一次性解锁 Pro；权益以已验证交易为准")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("说明")
            }
        }
        .navigationTitle("设置")
        .task {
            await proEntitlementController.loadProductIfNeeded()
        }
    }

    private var statusTitle: String {
        switch proEntitlementController.entitlement {
        case .unknown:
            return "正在确认购买状态…"
        case .free:
            return "免费版"
        case .pro:
            return "Pro 已解锁"
        }
    }

    private var canPurchase: Bool {
        guard !proEntitlementController.isPro, !proEntitlementController.isBusy else {
            return false
        }
        if case .loaded = proEntitlementController.productState {
            return true
        }
        return false
    }

    @ViewBuilder
    private var productContent: some View {
        switch proEntitlementController.productState {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("正在加载商品信息…")
            }
        case .loaded(let product):
            VStack(alignment: .leading, spacing: 4) {
                Text(product.displayName)
                    .font(.headline)
                Text("\(product.displayPrice) · 一次性买断")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .failed:
            VStack(alignment: .leading, spacing: 8) {
                Text("商品信息加载失败")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("重新加载") {
                    Task { @MainActor in
                        await proEntitlementController.reloadProduct()
                    }
                }
                .disabled(proEntitlementController.isBusy)
            }
        }
    }

    private var purchaseMessage: String? {
        switch proEntitlementController.purchaseStatus {
        case .idle:
            return nil
        case .purchasing:
            return "正在处理购买…"
        case .pending:
            return "购买正在等待处理，完成后会自动解锁"
        case .cancelled:
            return "已取消购买"
        case .failed(let error):
            return failureMessage(for: error)
        case .restoring:
            return "正在恢复购买…"
        case .restoreNotFound:
            return "未找到可恢复的购买"
        case .restored:
            return "已恢复购买"
        case .unlocked:
            return "Pro 已解锁"
        }
    }

    private func failureMessage(for error: PurchaseError) -> String {
        switch error {
        case .storeNotConfigured:
            return "当前环境未配置商店"
        case .productLoadFailed, .productUnavailable:
            return "商品信息加载失败，请稍后重试"
        case .purchaseFailed:
            return "购买失败，请稍后重试"
        case .verificationFailed:
            return "购买验证失败，未能解锁"
        case .restoreFailed:
            return "恢复购买失败，请稍后重试"
        }
    }
}
