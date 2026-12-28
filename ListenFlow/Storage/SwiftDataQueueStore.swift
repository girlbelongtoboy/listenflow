import Foundation
import SwiftData

@MainActor
final class SwiftDataQueueStore: QueueStoring {
    private let container: ModelContainer?
    private let context: ModelContext?
    private let saveHandler: ((ModelContext) throws -> Void)?

    init(
        container: ModelContainer?,
        saveHandler: ((ModelContext) throws -> Void)? = nil
    ) {
        self.container = container
        if let container = container {
            let context = ModelContext(container)
            context.autosaveEnabled = false
            self.context = context
        } else {
            self.context = nil
        }
        self.saveHandler = saveHandler
    }

    static var schema: Schema {
        Schema([
            QueueEntryRecord.self,
            PlaybackStateRecord.self,
            PlaybackProgressRecord.self
        ])
    }

    static func makeDefault() -> SwiftDataQueueStore {
        make(containerProvider: {
            let configuration = ModelConfiguration(
                "ListenFlowQueue",
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
            return try ModelContainer(for: schema, configurations: [configuration])
        })
    }

    static func make(containerProvider: () throws -> ModelContainer) -> SwiftDataQueueStore {
        do {
            return SwiftDataQueueStore(container: try containerProvider())
        } catch {
            return SwiftDataQueueStore(container: nil)
        }
    }

    func loadQueue() async throws -> [PlaybackItem] {
        try await loadState().items
    }

    func loadState() async throws -> QueuePersistedState {
        try withContext { context in
            let records = try context.fetch(FetchDescriptor<QueueEntryRecord>())
            let sortedRecords = records.sorted { left, right in
                if left.position == right.position {
                    return left.id.uuidString < right.id.uuidString
                }
                return left.position < right.position
            }

            var seenItemIDs = Set<UUID>()
            var items: [PlaybackItem] = []
            for record in sortedRecords {
                guard !seenItemIDs.contains(record.id), let item = record.toPlaybackItem() else {
                    continue
                }
                seenItemIDs.insert(record.id)
                items.append(item)
            }

            let stateRecords = try context.fetch(FetchDescriptor<PlaybackStateRecord>())
            let stateRecord = stateRecords.first { $0.key == PlaybackStateRecord.singletonKey }
            var currentItemID = stateRecord?.currentItemID
            if let candidate = currentItemID, !seenItemIDs.contains(candidate) {
                currentItemID = nil
                stateRecord?.currentItemID = nil
                stateRecord?.updatedAt = Date()
                try? saveContext(context)
            }

            return QueuePersistedState(items: items, currentItemID: currentItemID)
        }
    }

    func saveQueue(_ items: [PlaybackItem], currentItemID: UUID?) async throws {
        try withContext { context in
            var seenItemIDs = Set<UUID>()
            var normalizedItems: [PlaybackItem] = []
            for item in items where !seenItemIDs.contains(item.id) {
                seenItemIDs.insert(item.id)
                normalizedItems.append(item)
            }

            let normalizedCurrentID: UUID?
            if let currentItemID = currentItemID, seenItemIDs.contains(currentItemID) {
                normalizedCurrentID = currentItemID
            } else {
                normalizedCurrentID = nil
            }

            let existingEntries = try context.fetch(FetchDescriptor<QueueEntryRecord>())
            for record in existingEntries {
                context.delete(record)
            }

            for (index, item) in normalizedItems.enumerated() {
                context.insert(QueueEntryRecord(item: item, position: index))
            }

            let existingStates = try context.fetch(FetchDescriptor<PlaybackStateRecord>())
            for record in existingStates {
                context.delete(record)
            }
            context.insert(
                PlaybackStateRecord(
                    key: PlaybackStateRecord.singletonKey,
                    currentItemID: normalizedCurrentID,
                    updatedAt: Date()
                )
            )

            try saveContext(context)
        }
    }

    func loadProgress(itemID: UUID) async throws -> PlaybackProgress? {
        try withContext { context in
            let records = try context.fetch(FetchDescriptor<PlaybackProgressRecord>())
            return records.first { $0.itemID == itemID }?.toPlaybackProgress()
        }
    }

    func loadRecentProgress(limit: Int) async throws -> [PlaybackProgress] {
        guard limit > 0 else { return [] }
        return try withContext { context in
            let records = try context.fetch(FetchDescriptor<PlaybackProgressRecord>())
            let sorted = records
                .compactMap { $0.toPlaybackProgress() }
                .sorted { $0.updatedAt > $1.updatedAt }

            var seenItemIDs = Set<UUID>()
            var result: [PlaybackProgress] = []
            for progress in sorted where !seenItemIDs.contains(progress.itemID) {
                seenItemIDs.insert(progress.itemID)
                result.append(progress)
                if result.count == limit {
                    break
                }
            }
            return result
        }
    }

    func saveProgress(_ progress: PlaybackProgress) async throws {
        guard progress.position.isFinite, progress.position >= 0 else { return }
        let sanitized = Self.sanitizedProgress(progress)

        try withContext { context in
            let records = try context.fetch(FetchDescriptor<PlaybackProgressRecord>())
            if let existing = records.first(where: { $0.itemID == sanitized.itemID }) {
                existing.apply(sanitized)
            } else {
                context.insert(PlaybackProgressRecord(progress: sanitized))
            }
            try saveContext(context)
        }
    }

    private static func sanitizedProgress(_ progress: PlaybackProgress) -> PlaybackProgress {
        let normalizedDuration: TimeInterval?
        if let duration = progress.duration, duration.isFinite, duration > 0 {
            normalizedDuration = duration
        } else {
            normalizedDuration = nil
        }

        var position = progress.position
        if let normalizedDuration = normalizedDuration {
            position = min(position, normalizedDuration)
        }

        return PlaybackProgress(
            itemID: progress.itemID,
            title: progress.title,
            position: position,
            duration: normalizedDuration,
            updatedAt: progress.updatedAt
        )
    }

    private func withContext<T>(_ operation: (ModelContext) throws -> T) throws -> T {
        guard let context = context else {
            throw QueueStoreError.persistenceUnavailable
        }
        do {
            return try operation(context)
        } catch let error as QueueStoreError {
            context.rollback()
            throw error
        } catch {
            context.rollback()
            throw QueueStoreError.persistenceUnavailable
        }
    }

    private func saveContext(_ context: ModelContext) throws {
        if let saveHandler = saveHandler {
            try saveHandler(context)
        } else {
            try context.save()
        }
    }
}
