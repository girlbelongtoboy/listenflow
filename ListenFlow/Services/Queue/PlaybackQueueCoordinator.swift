import Combine
import Foundation

@MainActor
final class PlaybackQueueCoordinator: PlaybackControlling {
    static let nearEndTolerance: TimeInterval = 1

    private let playbackController: any PlaybackControlling
    private let resolver: any StreamResolver
    private let queueController: QueueController
    private let store: any QueueStoring
    private let progressThrottler: PlaybackProgressThrottler
    private let preferenceStore: any PreferenceStoring
    private let now: @MainActor () -> Date

    private var preferences: PlaybackPreferences
    private var cancellables: Set<AnyCancellable> = []

    private var activeItemID: UUID?
    private var activePresentationID: UUID?
    private var activeItemTitle = ""
    private var activeItemDuration: TimeInterval?
    private var activeItemTrackedInQueue = false
    private var activeGeneration = UUID()
    private var activeTask: Task<PlayerPresentation?, Never>?
    private var lastObservedPhase: PlaybackPhase?

    var isAvailable: Bool { playbackController.isAvailable }
    var snapshot: PlaybackSnapshot { playbackController.snapshot }
    var snapshotPublisher: AnyPublisher<PlaybackSnapshot, Never> {
        playbackController.snapshotPublisher
    }
    var seekStep: TimeInterval { preferences.seekStep }

    init(
        playbackController: any PlaybackControlling,
        resolver: any StreamResolver,
        queueController: QueueController,
        store: any QueueStoring,
        preferenceStore: any PreferenceStoring,
        now: @escaping @MainActor () -> Date = { Date() },
        progressInterval: TimeInterval = PlaybackProgressThrottler.defaultMinimumInterval
    ) {
        self.playbackController = playbackController
        self.resolver = resolver
        self.queueController = queueController
        self.store = store
        self.preferenceStore = preferenceStore
        self.now = now
        self.preferences = preferenceStore.load()
        self.progressThrottler = PlaybackProgressThrottler(
            store: store,
            now: now,
            minimumInterval: progressInterval
        )

        progressThrottler.onSaved = { [weak queueController] progress in
            queueController?.applyRecentProgress(progress)
        }
        progressThrottler.onError = { [weak queueController] _ in
            queueController?.reportPersistenceFailure()
        }

        playbackController.snapshotPublisher
            .sink { [weak self] snapshot in
                self?.handleSnapshot(snapshot)
            }
            .store(in: &cancellables)

        queueController.$queue
            .sink { [weak self] queue in
                self?.handleQueueChange(queue)
            }
            .store(in: &cancellables)
    }

    func load(_ presentation: PlayerPresentation) {
        cancelActiveTaskAndInvalidateGeneration()
        let generation = activeGeneration
        flushCurrentProgress(force: true)
        configureActivePresentation(presentation, trackedInQueue: nil)
        lastObservedPhase = nil
        let initialRate = preferences.playbackRate

        guard
            case .item(let item) = presentation.target,
            presentation.stream.supportsSeeking
        else {
            playbackController.load(presentation, resumeTime: nil, initialRate: initialRate)
            return
        }

        playbackController.stop()
        activeTask = Task<PlayerPresentation?, Never> { [weak self] in
            guard let self = self else { return nil }
            return await self.performDirectLoad(
                presentation: presentation,
                item: item,
                generation: generation,
                initialRate: initialRate
            )
        }
    }

    func load(
        _ presentation: PlayerPresentation,
        resumeTime: TimeInterval?,
        initialRate: Double
    ) {
        cancelActiveTaskAndInvalidateGeneration()
        flushCurrentProgress(force: true)
        configureActivePresentation(presentation, trackedInQueue: nil)
        lastObservedPhase = nil
        playbackController.load(
            presentation,
            resumeTime: resumeTime,
            initialRate: initialRate
        )
    }

    @discardableResult
    func playFromQueue(_ item: PlaybackItem) async -> PlayerPresentation? {
        cancelActiveTaskAndInvalidateGeneration()
        let generation = activeGeneration
        flushCurrentProgress(force: true)
        resetActiveTracking(for: item, trackedInQueue: true)
        queueController.setCurrentItemID(item.id)
        playbackController.stop()
        lastObservedPhase = nil

        let task = Task<PlayerPresentation?, Never> { [weak self] in
            guard let self = self else { return nil }
            return await self.performQueuePlayback(item: item, generation: generation)
        }
        activeTask = task
        let presentation = await task.value
        if activeGeneration == generation {
            activeTask = nil
        }
        return presentation
    }

    func play() {
        playbackController.play()
    }

    func pause() {
        let previousObservedPhase = lastObservedPhase
        playbackController.pause()
        let phaseAfter = playbackController.snapshot.phase
        switch phaseAfter {
        case .paused:
            if previousObservedPhase != .paused {
                flushCurrentProgress(force: true)
            }
        case .loading:
            flushCurrentProgress(force: true)
        default:
            break
        }
    }

    func togglePlayback() {
        let phaseBefore = playbackController.snapshot.phase
        playbackController.togglePlayback()
        let phaseAfter = playbackController.snapshot.phase
        switch phaseAfter {
        case .paused:
            if phaseBefore != .paused {
                flushCurrentProgress(force: true)
            }
        case .loading:
            if phaseBefore == .loading {
                flushCurrentProgress(force: true)
            }
        default:
            break
        }
    }

    func seek(to time: TimeInterval) {
        playbackController.seek(to: time)
    }

    func seek(by delta: TimeInterval) {
        playbackController.seek(by: delta)
    }

    func setRate(_ rate: Double) {
        guard rate.isFinite else { return }
        let clamped = PlaybackPreferences.clampedRate(rate)
        playbackController.setRate(clamped)
        let updated = PlaybackPreferences(
            playbackRate: clamped,
            seekStep: preferences.seekStep
        )
        preferences = updated
        preferenceStore.save(updated)
    }

    func stop() {
        flushCurrentProgress(force: true)
        cancelActiveTaskAndInvalidateGeneration()
        clearActiveTracking()
        playbackController.stop()
    }

    private func performDirectLoad(
        presentation: PlayerPresentation,
        item: PlaybackItem,
        generation: UUID,
        initialRate: Double
    ) async -> PlayerPresentation? {
        guard isCurrent(generation: generation, itemID: item.id), !Task.isCancelled else {
            return nil
        }
        await progressThrottler.awaitPendingWrites()
        guard isCurrent(generation: generation, itemID: item.id), !Task.isCancelled else {
            return nil
        }

        var stored: PlaybackProgress?
        do {
            stored = try await store.loadProgress(itemID: item.id)
        } catch {
            queueController.reportPersistenceFailure()
        }
        guard isCurrent(generation: generation, itemID: item.id), !Task.isCancelled else {
            return nil
        }

        let resumeTime = Self.resumeTime(
            for: stored,
            fallbackDuration: presentation.duration ?? item.duration
        )
        activePresentationID = presentation.id
        lastObservedPhase = nil
        playbackController.load(
            presentation,
            resumeTime: resumeTime,
            initialRate: initialRate
        )
        return nil
    }

    private func performQueuePlayback(
        item: PlaybackItem,
        generation: UUID
    ) async -> PlayerPresentation? {
        guard isCurrent(generation: generation, itemID: item.id), !Task.isCancelled else {
            return nil
        }

        let stream: ResolvedStream
        do {
            stream = try await resolver.resolve(.item(item))
        } catch let error as StreamResolverError {
            if error != .cancelled {
                queueController.reportPlaybackFailure(error.displayMessage)
            }
            clearActiveTrackingIfCurrent(generation: generation, itemID: item.id)
            return nil
        } catch {
            queueController.reportPlaybackFailure(StreamResolverError.requestFailed.displayMessage)
            clearActiveTrackingIfCurrent(generation: generation, itemID: item.id)
            return nil
        }

        guard isCurrent(generation: generation, itemID: item.id), !Task.isCancelled else {
            return nil
        }

        let presentation = PlayerPresentation(
            id: item.id,
            target: .item(item),
            title: item.title,
            duration: item.duration,
            stream: stream
        )

        var resumeTime: TimeInterval?
        if stream.supportsSeeking {
            await progressThrottler.awaitPendingWrites()
            guard isCurrent(generation: generation, itemID: item.id), !Task.isCancelled else {
                return nil
            }

            var stored: PlaybackProgress?
            do {
                stored = try await store.loadProgress(itemID: item.id)
            } catch {
                queueController.reportPersistenceFailure()
            }
            guard isCurrent(generation: generation, itemID: item.id), !Task.isCancelled else {
                return nil
            }
            resumeTime = Self.resumeTime(for: stored, fallbackDuration: item.duration)
        }

        activePresentationID = presentation.id
        lastObservedPhase = nil
        playbackController.load(
            presentation,
            resumeTime: resumeTime,
            initialRate: preferences.playbackRate
        )
        return presentation
    }

    private func handleSnapshot(_ snapshot: PlaybackSnapshot) {
        guard
            let presentationID = activePresentationID,
            snapshot.itemID == presentationID,
            let itemID = activeItemID
        else {
            return
        }

        let previousPhase = lastObservedPhase
        lastObservedPhase = snapshot.phase
        let duration = snapshot.duration ?? activeItemDuration

        switch snapshot.phase {
        case .playing, .buffering:
            let progress = PlaybackProgress(
                itemID: itemID,
                title: activeItemTitle,
                position: snapshot.currentTime,
                duration: duration,
                updatedAt: now()
            )
            progressThrottler.submit(progress, phase: snapshot.phase, force: false)

        case .ended:
            guard previousPhase != .ended else { return }
            let endedProgress = PlaybackProgress(
                itemID: itemID,
                title: activeItemTitle,
                position: 0,
                duration: duration,
                updatedAt: now()
            )
            progressThrottler.submit(endedProgress, phase: .ended, force: true)
            handleEndedAutoAdvance(finishedItemID: itemID)

        case .idle, .loading, .paused, .failed:
            break
        }
    }

    private func handleEndedAutoAdvance(finishedItemID: UUID) {
        guard activeItemID == finishedItemID, activeItemTrackedInQueue else { return }
        let queue = queueController.queue
        guard
            let currentIndex = queue.firstIndex(where: { $0.id == finishedItemID }),
            currentIndex + 1 < queue.count
        else {
            return
        }
        let nextItem = queue[currentIndex + 1]

        cancelActiveTaskAndInvalidateGeneration()
        let generation = activeGeneration
        resetActiveTracking(for: nextItem, trackedInQueue: true)
        queueController.setCurrentItemID(nextItem.id)

        activeTask = Task<PlayerPresentation?, Never> { [weak self] in
            guard let self = self else { return nil }
            self.playbackController.stop()
            return await self.performQueuePlayback(item: nextItem, generation: generation)
        }
    }

    private func handleQueueChange(_ queue: [PlaybackItem]) {
        guard activeItemTrackedInQueue, let itemID = activeItemID else { return }
        guard !queue.contains(where: { $0.id == itemID }) else { return }

        flushCurrentProgress(force: true)
        cancelActiveTaskAndInvalidateGeneration()
        clearActiveTracking()
        playbackController.stop()
    }

    private func configureActivePresentation(
        _ presentation: PlayerPresentation,
        trackedInQueue: Bool?
    ) {
        let item: PlaybackItem?
        if case .item(let targetItem) = presentation.target {
            item = targetItem
        } else {
            item = nil
        }

        activeItemID = item?.id
        activeItemTitle = item?.title ?? presentation.title
        activeItemDuration = item?.duration ?? presentation.duration
        activePresentationID = presentation.id

        if let trackedInQueue = trackedInQueue {
            activeItemTrackedInQueue = trackedInQueue
        } else if let item = item {
            activeItemTrackedInQueue = queueController.contains(item.id)
        } else {
            activeItemTrackedInQueue = false
        }

        if let item = item, queueController.contains(item.id) {
            queueController.setCurrentItemID(item.id)
        } else {
            queueController.setCurrentItemID(nil)
        }
    }

    private func resetActiveTracking(for item: PlaybackItem, trackedInQueue: Bool) {
        activeItemID = item.id
        activeItemTitle = item.title
        activeItemDuration = item.duration
        activePresentationID = nil
        activeItemTrackedInQueue = trackedInQueue
        lastObservedPhase = nil
    }

    private func clearActiveTracking() {
        activeItemID = nil
        activePresentationID = nil
        activeItemTitle = ""
        activeItemDuration = nil
        activeItemTrackedInQueue = false
        lastObservedPhase = nil
    }

    private func clearActiveTrackingIfCurrent(generation: UUID, itemID: UUID) {
        guard isCurrent(generation: generation, itemID: itemID), activePresentationID == nil else {
            return
        }
        clearActiveTracking()
    }

    private func cancelActiveTaskAndInvalidateGeneration() {
        activeTask?.cancel()
        activeTask = nil
        activeGeneration = UUID()
    }

    private func isCurrent(generation: UUID, itemID: UUID) -> Bool {
        activeGeneration == generation && activeItemID == itemID
    }

    private func currentProgress() -> PlaybackProgress? {
        guard let itemID = activeItemID, let presentationID = activePresentationID else {
            return nil
        }
        let snapshot = playbackController.snapshot
        guard snapshot.itemID == presentationID else { return nil }
        let position = snapshot.phase == .ended ? 0 : snapshot.currentTime
        return PlaybackProgress(
            itemID: itemID,
            title: activeItemTitle,
            position: position,
            duration: snapshot.duration ?? activeItemDuration,
            updatedAt: now()
        )
    }

    private func flushCurrentProgress(force: Bool) {
        guard let progress = currentProgress() else { return }
        progressThrottler.submit(
            progress,
            phase: playbackController.snapshot.phase,
            force: force
        )
    }

    private static func resumeTime(
        for progress: PlaybackProgress?,
        fallbackDuration: TimeInterval?
    ) -> TimeInterval? {
        guard let progress = progress else { return nil }
        let position = progress.position
        guard position.isFinite, position > 0 else { return nil }

        let duration = progress.duration ?? fallbackDuration
        if let duration = duration, duration.isFinite, duration > 0 {
            if position >= duration - nearEndTolerance {
                return nil
            }
            return min(position, duration)
        }
        return position
    }
}
