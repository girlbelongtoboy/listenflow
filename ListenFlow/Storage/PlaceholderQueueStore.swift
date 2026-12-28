import Foundation

@MainActor
struct PlaceholderQueueStore: QueueStoring {
    func loadQueue() async throws -> [PlaybackItem] {
        throw QueueStoreError.storageNotConfigured
    }

    func loadState() async throws -> QueuePersistedState {
        throw QueueStoreError.storageNotConfigured
    }

    func saveQueue(_ items: [PlaybackItem], currentItemID: UUID?) async throws {
        throw QueueStoreError.storageNotConfigured
    }

    func loadProgress(itemID: UUID) async throws -> PlaybackProgress? {
        throw QueueStoreError.storageNotConfigured
    }

    func loadRecentProgress(limit: Int) async throws -> [PlaybackProgress] {
        throw QueueStoreError.storageNotConfigured
    }

    func saveProgress(_ progress: PlaybackProgress) async throws {
        throw QueueStoreError.storageNotConfigured
    }
}
