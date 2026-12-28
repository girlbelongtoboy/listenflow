import Foundation

@MainActor
final class PlaybackProgressThrottler {
    static let defaultMinimumInterval: TimeInterval = 5

    private struct LastSave {
        let itemID: UUID
        let position: TimeInterval
        let savedAt: Date
    }

    var onSaved: (@MainActor (PlaybackProgress) -> Void)?
    var onError: (@MainActor (QueueStoreError) -> Void)?

    private let store: any QueueStoring
    private let now: @MainActor () -> Date
    private let minimumInterval: TimeInterval
    private var lastSave: LastSave?
    private var writeChain: Task<Void, Never>?
    private var pendingWrites = 0

    init(
        store: any QueueStoring,
        now: @escaping @MainActor () -> Date = { Date() },
        minimumInterval: TimeInterval = PlaybackProgressThrottler.defaultMinimumInterval
    ) {
        self.store = store
        self.now = now
        if minimumInterval.isFinite, minimumInterval > 0 {
            self.minimumInterval = minimumInterval
        } else {
            self.minimumInterval = 0
        }
    }

    func submit(_ progress: PlaybackProgress, phase: PlaybackPhase, force: Bool = false) {
        guard progress.position.isFinite, progress.position >= 0 else { return }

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

        let sanitized = PlaybackProgress(
            itemID: progress.itemID,
            title: progress.title,
            position: position,
            duration: normalizedDuration,
            updatedAt: progress.updatedAt
        )

        let currentDate = now()
        if !force {
            switch phase {
            case .playing, .buffering:
                break
            case .idle, .loading, .paused, .ended, .failed:
                return
            }

            if let lastSave = lastSave {
                if
                    lastSave.itemID == sanitized.itemID,
                    abs(lastSave.position - sanitized.position) < 0.0001
                {
                    return
                }
                if currentDate.timeIntervalSince(lastSave.savedAt) < minimumInterval {
                    return
                }
            }
        }

        lastSave = LastSave(
            itemID: sanitized.itemID,
            position: sanitized.position,
            savedAt: currentDate
        )
        enqueue(sanitized)
    }

    func awaitPendingWrites() async {
        while pendingWrites > 0 {
            guard let chain = writeChain else { break }
            await chain.value
        }
    }

    private func enqueue(_ progress: PlaybackProgress) {
        let previous = writeChain
        let store = self.store
        pendingWrites += 1
        writeChain = Task { [weak self] in
            await previous?.value
            do {
                try await store.saveProgress(progress)
                self?.onSaved?(progress)
            } catch {
                let storeError = (error as? QueueStoreError) ?? .persistenceUnavailable
                self?.onError?(storeError)
            }
            self?.pendingWrites -= 1
        }
    }
}
