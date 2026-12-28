import Foundation

struct QueuePersistedState: Equatable, Sendable {
    let items: [PlaybackItem]
    let currentItemID: UUID?

    static let empty = QueuePersistedState(items: [], currentItemID: nil)
}

@MainActor
protocol QueueStoring: Sendable {
    func loadQueue() async throws -> [PlaybackItem]
    func loadState() async throws -> QueuePersistedState
    func saveQueue(_ items: [PlaybackItem], currentItemID: UUID?) async throws
    func loadProgress(itemID: UUID) async throws -> PlaybackProgress?
    func loadRecentProgress(limit: Int) async throws -> [PlaybackProgress]
    func saveProgress(_ progress: PlaybackProgress) async throws
}

enum QueueStoreError: Error, Equatable, Sendable {
    case storageNotConfigured
    case persistenceUnavailable
}
