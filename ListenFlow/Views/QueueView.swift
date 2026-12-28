import Foundation
import SwiftUI

@MainActor
struct QueueView: View {
    @EnvironmentObject private var queueController: QueueController
    let coordinator: PlaybackQueueCoordinator

    @State private var startingItemID: UUID?
    @State private var playerPresentation: PlayerPresentation?

    var body: some View {
        List {
            if let notice = queueController.notice {
                Section {
                    Text(notice)
                        .foregroundStyle(.orange)
                }
            }

            if queueController.isRestoring {
                Section {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在载入本地队列")
                    }
                }
            }

            Section {
                if queueController.queue.isEmpty {
                    Text("队列为空")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(queueController.queue) { item in
                        queueRow(item)
                    }
                    .onDelete { offsets in
                        queueController.removeFromQueue(at: offsets)
                    }
                    .onMove { source, destination in
                        queueController.moveQueue(from: source, to: destination)
                    }
                }
            } header: {
                Text("当前队列")
            } footer: {
                Text(
                    queueController.isPro
                        ? "Pro 已解锁，队列数量不限"
                        : "免费版队列最多 3 条，解锁 Pro 可添加更多"
                )
            }

            if !queueController.recentProgress.isEmpty {
                Section {
                    ForEach(queueController.recentProgress, id: \.itemID) { progress in
                        recentRow(progress)
                    }
                } header: {
                    Text("最近播放")
                }
            }

            Section {
                Text("当前为静态模拟界面，未连接真实服务")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("队列")
        .toolbar {
            EditButton()
        }
        .navigationDestination(isPresented: playerPresented) {
            if let presentation = playerPresentation {
                PlayerView(
                    presentation: presentation,
                    controller: coordinator,
                    startsPlayback: false
                )
            }
        }
    }

    private var playerPresented: Binding<Bool> {
        Binding(
            get: { playerPresentation != nil },
            set: { isPresented in
                if !isPresented {
                    playerPresentation = nil
                }
            }
        )
    }

    @ViewBuilder
    private func queueRow(_ item: PlaybackItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.title)
                    .font(.headline)
                if queueController.currentItemID == item.id {
                    Text("当前")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
            }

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

            Button(startingItemID == item.id ? "正在准备..." : "播放") {
                startPlayback(item)
            }
            .buttonStyle(.borderedProminent)
            .disabled(startingItemID != nil)
        }
        .padding(.vertical, 4)
    }

    private func recentRow(_ progress: PlaybackProgress) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(progress.title)
                .font(.subheadline)
            Text(progressSummary(progress))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func startPlayback(_ item: PlaybackItem) {
        startingItemID = item.id
        Task { @MainActor in
            let presentation = await coordinator.playFromQueue(item)
            startingItemID = nil
            if let presentation = presentation {
                playerPresentation = presentation
            }
        }
    }

    private func progressSummary(_ progress: PlaybackProgress) -> String {
        let position = formattedDuration(max(0, progress.position))
        if let duration = progress.duration, duration > 0 {
            return "\(position) / \(formattedDuration(duration))"
        }
        return position
    }

    private func formattedDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}
