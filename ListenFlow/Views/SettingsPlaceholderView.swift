import SwiftUI

@MainActor
struct SettingsPlaceholderView: View {
    @EnvironmentObject private var queueController: QueueController

    var body: some View {
        List {
            Section {
                Text(queueController.isPro ? "Pro 已解锁（模拟）" : "免费版")
                if !queueController.isPro {
                    Text("免费版队列最多 3 条")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("当前状态")
            }

            Section {
                Button("解锁 Pro") {
                    queueController.simulateUnlockPro()
                }

                Button("恢复购买") {
                    queueController.simulateRestorePurchases()
                }

                if let notice = queueController.notice {
                    Text(notice)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Pro")
            }

            Section {
                Text("当前为静态模拟界面，未连接真实服务")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("说明")
            }
        }
        .navigationTitle("设置")
    }
}
