import Combine
import Foundation

@MainActor
final class QueueController: ObservableObject {
    static let recentProgressLimit = 20

    private enum Messages {
        static let freeLimit = "免费版队列最多 3 条，解锁 Pro 可添加更多"
        static let duplicate = "该内容已在队列中"
        static let persistenceUnavailable = "本地存储暂不可用，队列与进度可能无法保存"
    }

    @Published private(set) var queue: [PlaybackItem]
    @Published private(set) var currentItemID: UUID?
    @Published private(set) var recentProgress: [PlaybackProgress]
    @Published private(set) var entitlementState: ProEntitlementState
    @Published private(set) var notice: String?
    @Published private(set) var isRestoring: Bool

    private let store: any QueueStoring
    private let policy: ProAccessPolicy
    private var entitlementCancellable: AnyCancellable?
    private var hasRestored = false
    private var queueWriteChain: Task<Void, Never>?
    private var pendingQueueWrites = 0

    init(
        store: any QueueStoring,
        policy: ProAccessPolicy = ProAccessPolicy(),
        entitlementPublisher: AnyPublisher<ProEntitlementState, Never>
    ) {
        self.store = store
        self.policy = policy
        self.queue = []
        self.currentItemID = nil
        self.recentProgress = []
        self.entitlementState = .unknown
        self.notice = nil
        self.isRestoring = false
        let cancellable = entitlementPublisher
            .sink { [weak self] state in
                self?.applyEntitlement(state)
            }
        self.entitlementCancellable = cancellable
    }

    var isPro: Bool {
        entitlementState == .pro
    }

    var canAddMoreToQueue: Bool {
        policy.canAdd(currentCount: queue.count, isPro: isPro)
    }

    func contains(_ itemID: UUID) -> Bool {
        queue.contains { $0.id == itemID }
    }

    func restore() async {
        guard !hasRestored, !isRestoring else { return }
        isRestoring = true
        defer { isRestoring = false }

        do {
            let state = try await store.loadState()
            let recent = try await store.loadRecentProgress(limit: Self.recentProgressLimit)
            hasRestored = true
            queue = state.items
            if let current = state.currentItemID, state.items.contains(where: { $0.id == current }) {
                currentItemID = current
            } else {
                currentItemID = nil
            }
            recentProgress = recent
            notice = nil
        } catch {
            hasRestored = true
            queue = []
            currentItemID = nil
            recentProgress = []
            notice = Messages.persistenceUnavailable
        }
    }

    func addToQueue(_ item: PlaybackItem) {
        if contains(item.id) {
            notice = Messages.duplicate
            return
        }
        guard canAddMoreToQueue else {
            notice = Messages.freeLimit
            return
        }
        queue.append(item)
        notice = nil
        persistQueue()
    }

    func removeFromQueue(at offsets: IndexSet) {
        let validOffsets = offsets.filter { queue.indices.contains($0) }.sorted()
        guard !validOffsets.isEmpty else { return }

        let removedIDs = Set(validOffsets.map { queue[$0].id })
        let previousQueue = queue
        let oldCurrentIndex = currentItemID.flatMap { id in
            previousQueue.firstIndex { $0.id == id }
        }

        var newQueue = previousQueue
        for index in validOffsets.reversed() {
            newQueue.remove(at: index)
        }

        var newCurrentItemID = currentItemID
        if let currentItemID = currentItemID, removedIDs.contains(currentItemID) {
            if let oldIndex = oldCurrentIndex {
                let next = previousQueue.enumerated().first { offset, element in
                    offset > oldIndex && !removedIDs.contains(element.id)
                }?.element
                let previous = previousQueue.enumerated().reversed().first { offset, element in
                    offset < oldIndex && !removedIDs.contains(element.id)
                }?.element
                newCurrentItemID = next?.id ?? previous?.id
            } else {
                newCurrentItemID = nil
            }
        }

        if let candidate = newCurrentItemID, !newQueue.contains(where: { $0.id == candidate }) {
            newCurrentItemID = nil
        }

        queue = newQueue
        currentItemID = newCurrentItemID
        notice = nil
        persistQueue()
    }

    func moveQueue(from source: IndexSet, to destination: Int) {
        let originalIDs = queue.map { $0.id }
        let moving = source.sorted().compactMap { queue.indices.contains($0) ? queue[$0] : nil }
        guard !moving.isEmpty else { return }
        let removedBeforeDestination = source.filter { $0 < destination }.count

        for index in source.sorted(by: >) where queue.indices.contains(index) {
            queue.remove(at: index)
        }

        let targetIndex = max(0, min(destination - removedBeforeDestination, queue.count))
        queue.insert(contentsOf: moving, at: targetIndex)

        guard queue.map({ $0.id }) != originalIDs else { return }
        notice = nil
        persistQueue()
    }

    func setCurrentItemID(_ itemID: UUID?) {
        let validated = itemID.flatMap { candidate in
            queue.contains { $0.id == candidate } ? candidate : nil
        }
        guard validated != currentItemID else { return }
        currentItemID = validated
        persistQueue()
    }

    func clearNotice() {
        notice = nil
    }

    func reportPersistenceFailure() {
        notice = Messages.persistenceUnavailable
    }

    func reportPlaybackFailure(_ message: String) {
        notice = message
    }

    func applyRecentProgress(_ progress: PlaybackProgress) {
        recentProgress.removeAll { $0.itemID == progress.itemID }
        recentProgress.append(progress)
        recentProgress.sort { $0.updatedAt > $1.updatedAt }
        if recentProgress.count > Self.recentProgressLimit {
            recentProgress = Array(recentProgress.prefix(Self.recentProgressLimit))
        }
    }

    func awaitPendingQueueWrites() async {
        while pendingQueueWrites > 0 {
            guard let chain = queueWriteChain else { break }
            await chain.value
        }
    }

    private func applyEntitlement(_ state: ProEntitlementState) {
        guard entitlementState != state else { return }
        entitlementState = state
    }

    private func persistQueue() {
        let items = queue
        let currentID = currentItemID
        let store = self.store
        let previous = queueWriteChain
        pendingQueueWrites += 1
        queueWriteChain = Task { [weak self] in
            await previous?.value
            do {
                try await store.saveQueue(items, currentItemID: currentID)
            } catch {
                self?.reportPersistenceFailure()
            }
            self?.pendingQueueWrites -= 1
        }
    }
}
