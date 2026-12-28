import Foundation
import SwiftUI

@MainActor
struct ChannelItemsView: View {
    @ObservedObject var model: SearchFlowModel
    @EnvironmentObject private var queueController: QueueController

    var body: some View {
        List {
            if let notice = queueController.notice {
                Section {
                    Text(notice)
                        .foregroundStyle(.orange)
                }
            }

            if case .loading = model.resolveState {
                Section {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在准备播放状态")
                    }
                }
            }

            if case .failed(let error) = model.resolveState {
                Section {
                    Text(error.displayMessage)
                        .foregroundStyle(.red)
                }
            }

            if let loadMoreError = model.loadMoreError {
                Section {
                    Text(loadMoreError.displayMessage)
                        .foregroundStyle(.orange)
                }
            }

            if case .loaded(_, let page) = model.channelState {
                Section {
                    ForEach(page.items) { item in
                        itemRow(item)
                    }
                } header: {
                    Text("频道内容")
                }

                if page.nextCursor != nil {
                    Section {
                        if model.isLoadingMore {
                            ProgressView("加载更多...")
                        } else {
                            Button("加载更多") {
                                model.loadMoreChannelItems()
                            }
                        }
                    }
                }
            } else if case .empty = model.channelState {
                Text("该频道暂无可播放内容")
                    .foregroundStyle(.secondary)
            } else if case .failed(let error) = model.channelState {
                Text(error.displayMessage)
                    .foregroundStyle(.red)
            }

            Section {
                Text("当前为静态模拟界面，未连接真实服务")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("频道内容")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isLoading {
                    Button("取消") {
                        model.cancel()
                    }
                }
            }
        }
    }

    private var isLoading: Bool {
        if case .loading = model.resolveState {
            return true
        }
        return model.isLoadingMore
    }

    @ViewBuilder
    private func itemRow(_ item: PlaybackItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.headline)

            if let author = item.author {
                Text(author)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let duration = item.duration {
                Text(formattedDuration(duration))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("播放") {
                    model.play(item)
                }
                .buttonStyle(.borderedProminent)

                Button("添加到队列") {
                    queueController.addToQueue(item)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 4)
    }

    private func formattedDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}
