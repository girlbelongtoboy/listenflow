import Foundation

@MainActor
final class InMemoryQueueStore: QueueStoring {
    struct SaveQueueCall: Equatable {
        let items: [PlaybackItem]
        let currentItemID: UUID?
    }

    private(set) var storedState: QueuePersistedState
    private(set) var storedProgress: [UUID: PlaybackProgress]
    private(set) var loadStateCalls = 0
    private(set) var loadRecentProgressCalls = 0
    private(set) var loadProgressCalls = 0
    private(set) var startedQueueSaves = 0
    private(set) var startedProgressSaves = 0
    private(set) var savedQueues: [SaveQueueCall] = []
    private(set) var savedProgress: [PlaybackProgress] = []

    var loadStateError: QueueStoreError?
    var loadRecentProgressError: QueueStoreError?
    var loadProgressError: QueueStoreError?
    var saveQueueError: QueueStoreError?
    var saveProgressError: QueueStoreError?

    var holdQueueSaves = false
    var holdProgressSaves = false
    var holdProgressLoads = false

    private var queueSaveWaiters: [CheckedContinuation<Void, Never>] = []
    private var progressSaveWaiters: [CheckedContinuation<Void, Never>] = []
    private var progressLoadWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        state: QueuePersistedState = .empty,
        progress: [PlaybackProgress] = []
    ) {
        self.storedState = state
        var progressByItemID: [UUID: PlaybackProgress] = [:]
        for entry in progress {
            progressByItemID[entry.itemID] = entry
        }
        self.storedProgress = progressByItemID
    }

    func loadQueue() async throws -> [PlaybackItem] {
        try await loadState().items
    }

    func loadState() async throws -> QueuePersistedState {
        loadStateCalls += 1
        if let error = loadStateError {
            throw error
        }
        return storedState
    }

    func saveQueue(_ items: [PlaybackItem], currentItemID: UUID?) async throws {
        startedQueueSaves += 1
        await waitForQueueSaveRelease()
        if let error = saveQueueError {
            throw error
        }
        storedState = QueuePersistedState(items: items, currentItemID: currentItemID)
        savedQueues.append(SaveQueueCall(items: items, currentItemID: currentItemID))
    }

    func loadProgress(itemID: UUID) async throws -> PlaybackProgress? {
        loadProgressCalls += 1
        await waitForProgressLoadRelease()
        if let error = loadProgressError {
            throw error
        }
        return storedProgress[itemID]
    }

    func loadRecentProgress(limit: Int) async throws -> [PlaybackProgress] {
        loadRecentProgressCalls += 1
        if let error = loadRecentProgressError {
            throw error
        }
        guard limit > 0 else { return [] }
        return storedProgress.values
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(limit)
            .map { $0 }
    }

    func saveProgress(_ progress: PlaybackProgress) async throws {
        startedProgressSaves += 1
        await waitForProgressSaveRelease()
        if let error = saveProgressError {
            throw error
        }
        storedProgress[progress.itemID] = progress
        savedProgress.append(progress)
    }

    func releaseQueueSaves() {
        holdQueueSaves = false
        let waiters = queueSaveWaiters
        queueSaveWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    func releaseProgressSaves() {
        holdProgressSaves = false
        let waiters = progressSaveWaiters
        progressSaveWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    func releaseProgressLoads() {
        holdProgressLoads = false
        let waiters = progressLoadWaiters
        progressLoadWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    func releaseAll() {
        releaseQueueSaves()
        releaseProgressSaves()
        releaseProgressLoads()
    }

    private func waitForQueueSaveRelease() async {
        guard holdQueueSaves else { return }
        await withCheckedContinuation { continuation in
            queueSaveWaiters.append(continuation)
        }
    }

    private func waitForProgressSaveRelease() async {
        guard holdProgressSaves else { return }
        await withCheckedContinuation { continuation in
            progressSaveWaiters.append(continuation)
        }
    }

    private func waitForProgressLoadRelease() async {
        guard holdProgressLoads else { return }
        await withCheckedContinuation { continuation in
            progressLoadWaiters.append(continuation)
        }
    }
}
