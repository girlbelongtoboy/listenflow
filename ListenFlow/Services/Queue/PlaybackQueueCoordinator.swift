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
    private let audioSession: any AudioSessionControlling
    private let remoteCommands: any RemoteCommandControlling
    private let nowPlaying: any NowPlayingControlling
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
    private var isAudioSessionActive = false
    private var isRemoteCommandsRegistered = false
    private var isNowPlayingActive = false
    private var resumeAfterInterruption = false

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
        audioSession: any AudioSessionControlling,
        remoteCommands: any RemoteCommandControlling,
        nowPlaying: any NowPlayingControlling,
        now: @escaping @MainActor () -> Date = { Date() },
        progressInterval: TimeInterval = PlaybackProgressThrottler.defaultMinimumInterval
    ) {
        self.playbackController = playbackController
        self.resolver = resolver
        self.queueController = queueController
        self.store = store
        self.preferenceStore = preferenceStore
        self.audioSession = audioSession
        self.remoteCommands = remoteCommands
        self.nowPlaying = nowPlaying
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

        audioSession.events
            .sink { [weak self] event in
                self?.handleAudioSessionEvent(event)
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
            prepareSystemForPlayback()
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
        prepareSystemForPlayback()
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
        prepareSystemForPlaybackIfNeeded()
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
        prepareSystemForPlaybackIfNeeded()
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
        tearDownSystemIntegration()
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
        prepareSystemForPlayback()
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
        prepareSystemForPlayback()
        playbackController.load(
            presentation,
            resumeTime: resumeTime,
            initialRate: preferences.playbackRate
        )
        return presentation
    }

    private func handleSnapshot(_ snapshot: PlaybackSnapshot) {
        syncSystemState(with: snapshot)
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
        tearDownSystemIntegration()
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
        resumeAfterInterruption = false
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

    private func prepareSystemForPlaybackIfNeeded() {
        switch playbackController.snapshot.phase {
        case .idle, .failed:
            return
        default:
            prepareSystemForPlayback()
        }
    }

    private func prepareSystemForPlayback() {
        ensureAudioSessionActive()
        ensureRemoteCommandsRegistered()
    }

    private func ensureAudioSessionActive() {
        guard !isAudioSessionActive else { return }
        if audioSession.activateForPlayback() {
            isAudioSessionActive = true
        }
    }

    private func ensureRemoteCommandsRegistered() {
        guard !isRemoteCommandsRegistered else { return }
        remoteCommands.register { [weak self] command in
            guard let self = self else { return false }
            return self.handleRemoteCommand(command)
        }
        isRemoteCommandsRegistered = true
        remoteCommands.updateCapabilities(Self.capabilities(for: playbackController.snapshot))
    }

    private func tearDownSystemIntegration() {
        resumeAfterInterruption = false
        if isRemoteCommandsRegistered {
            remoteCommands.unregister()
            isRemoteCommandsRegistered = false
        }
        clearNowPlayingIfNeeded()
        if isAudioSessionActive {
            audioSession.deactivate()
            isAudioSessionActive = false
        }
    }

    private func handleAudioSessionEvent(_ event: AudioSessionEvent) {
        switch event {
        case .interruptionBegan:
            let phase = playbackController.snapshot.phase
            let wasActive = phase == .playing || phase == .buffering
            resumeAfterInterruption = wasActive
            isAudioSessionActive = false
            if wasActive {
                pause()
            }
        case .interruptionEnded(let shouldResume):
            let shouldResumePlayback = shouldResume && resumeAfterInterruption
            resumeAfterInterruption = false
            if shouldResumePlayback {
                play()
            }
        case .routeChanged(.oldDeviceUnavailable):
            let phase = playbackController.snapshot.phase
            if phase == .playing || phase == .buffering {
                pause()
            }
        }
    }

    private func handleRemoteCommand(_ command: RemoteCommand) -> Bool {
        switch command {
        case .play:
            guard canControlRemotePlayback() else { return false }
            play()
            return true
        case .pause:
            guard canControlRemotePlayback() else { return false }
            pause()
            return true
        case .togglePlayPause:
            guard canControlRemotePlayback() else { return false }
            togglePlayback()
            return true
        case .seekForward:
            return handleRemoteSeek(by: seekStep)
        case .seekBackward:
            return handleRemoteSeek(by: -seekStep)
        case .changePlaybackPosition(let position):
            return handleRemoteSeek(to: position)
        }
    }

    private func canControlRemotePlayback() -> Bool {
        let snapshot = playbackController.snapshot
        guard snapshot.itemID != nil else { return false }
        switch snapshot.phase {
        case .idle, .failed:
            return false
        case .loading, .buffering, .playing, .paused, .ended:
            return true
        }
    }

    private func handleRemoteSeek(by delta: TimeInterval) -> Bool {
        guard delta.isFinite else { return false }
        let snapshot = playbackController.snapshot
        guard let duration = Self.seekableDuration(for: snapshot) else { return false }
        let target = min(max(0, snapshot.currentTime + delta), duration)
        seek(to: target)
        return true
    }

    private func handleRemoteSeek(to position: TimeInterval) -> Bool {
        guard position.isFinite else { return false }
        let snapshot = playbackController.snapshot
        guard let duration = Self.seekableDuration(for: snapshot) else { return false }
        let target = min(max(0, position), duration)
        seek(to: target)
        return true
    }

    private func syncSystemState(with snapshot: PlaybackSnapshot) {
        if case .idle = snapshot.phase {
            clearNowPlayingIfNeeded()
        } else {
            nowPlaying.update(Self.makeNowPlayingState(from: snapshot))
            isNowPlayingActive = true
        }
        if isRemoteCommandsRegistered {
            remoteCommands.updateCapabilities(Self.capabilities(for: snapshot))
        }
    }

    private func clearNowPlayingIfNeeded() {
        guard isNowPlayingActive else { return }
        nowPlaying.clear()
        isNowPlayingActive = false
    }

    private static func seekableDuration(for snapshot: PlaybackSnapshot) -> TimeInterval? {
        guard snapshot.itemID != nil, snapshot.supportsSeeking else { return nil }
        guard let duration = snapshot.duration, duration.isFinite, duration > 0 else { return nil }
        switch snapshot.phase {
        case .buffering, .playing, .paused, .ended:
            return duration
        case .idle, .loading, .failed:
            return nil
        }
    }

    private static func capabilities(for snapshot: PlaybackSnapshot) -> RemoteCommandCapabilities {
        let hasItem = snapshot.itemID != nil
        let canControl: Bool
        if hasItem {
            switch snapshot.phase {
            case .idle, .failed:
                canControl = false
            case .loading, .buffering, .playing, .paused, .ended:
                canControl = true
            }
        } else {
            canControl = false
        }
        let canSeek = canControl && seekableDuration(for: snapshot) != nil
        return RemoteCommandCapabilities(
            canPlay: canControl,
            canPause: canControl,
            canTogglePlayPause: canControl,
            canSeekForward: canSeek,
            canSeekBackward: canSeek,
            canChangePlaybackPosition: canSeek
        )
    }

    private static func makeNowPlayingState(from snapshot: PlaybackSnapshot) -> NowPlayingState {
        let duration: TimeInterval?
        if let value = snapshot.duration, value.isFinite, value > 0 {
            duration = value
        } else {
            duration = nil
        }
        var elapsed = snapshot.currentTime.isFinite ? max(0, snapshot.currentTime) : 0
        if let duration = duration {
            elapsed = min(elapsed, duration)
        }
        let isPlaying = snapshot.phase == .playing || snapshot.phase == .buffering
        let playbackState: NowPlayingPlaybackState
        switch snapshot.phase {
        case .idle:
            playbackState = .stopped
        case .playing, .buffering:
            playbackState = .playing
        case .loading, .paused, .ended, .failed:
            playbackState = .paused
        }
        let rate = isPlaying && snapshot.rate.isFinite ? snapshot.rate : 0
        return NowPlayingState(
            title: snapshot.title,
            duration: duration,
            elapsedTime: elapsed,
            playbackRate: rate,
            playbackState: playbackState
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
