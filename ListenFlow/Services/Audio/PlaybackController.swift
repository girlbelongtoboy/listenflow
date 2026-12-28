import Combine
import Foundation

@MainActor
final class PlaybackController: ObservableObject, PlaybackControlling {
    static let maxRefreshAttempts = 2
    static let minimumRate = 0.5
    static let maximumRate = 2.0

    @Published private(set) var snapshot: PlaybackSnapshot

    var isAvailable: Bool { true }

    var snapshotPublisher: AnyPublisher<PlaybackSnapshot, Never> {
        $snapshot.eraseToAnyPublisher()
    }

    var seekStep: TimeInterval { PlaybackPreferences.defaultSeekStep }

    private enum Intent {
        case playing
        case paused
    }

    private let resolver: any StreamResolver
    private let service: any PlaybackService
    private let now: @MainActor () -> Date
    private let refreshLimit: Int

    private var currentPresentation: PlayerPresentation?
    private var currentToken: UUID?
    private var currentStream: ResolvedStream?
    private var intent: Intent = .paused
    private var isReady = false
    private var isBuffering = false
    private var lastTimeControlStatus: PlaybackTimeControlStatus = .paused
    private var didEnd = false
    private var activeFailure: PlaybackFailure?
    private var duration: TimeInterval?
    private var currentTime: TimeInterval = 0
    private var supportsSeeking = false
    private var desiredRate: Double = 1.0
    private var appliedRate: Double = 1.0
    private var refreshAttempts = 0
    private var isRefreshing = false
    private var refreshGeneration = UUID()
    private var activeResolveTask: Task<Void, Never>?
    private var pendingResumeTime: TimeInterval?

    init(
        resolver: any StreamResolver,
        service: any PlaybackService,
        now: @escaping @MainActor () -> Date = { Date() },
        maxRefreshAttempts: Int = PlaybackController.maxRefreshAttempts
    ) {
        self.resolver = resolver
        self.service = service
        self.now = now
        self.refreshLimit = max(1, maxRefreshAttempts)
        self.snapshot = .idle
        service.onEvent = { [weak self] event in
            self?.handleServiceEvent(event)
        }
    }

    func load(_ presentation: PlayerPresentation) {
        load(presentation, resumeTime: nil, initialRate: 1.0)
    }

    func load(
        _ presentation: PlayerPresentation,
        resumeTime: TimeInterval?,
        initialRate: Double
    ) {
        cancelResolveTask()
        currentToken = nil
        service.stop(token: nil)

        currentPresentation = presentation
        currentStream = presentation.stream
        intent = .playing
        isReady = false
        isBuffering = false
        lastTimeControlStatus = .paused
        didEnd = false
        activeFailure = nil
        duration = normalizedDuration(presentation.duration)
        supportsSeeking = presentation.stream.supportsSeeking
        let safeResumeTime = normalizedResumeTime(
            resumeTime,
            supportsSeeking: supportsSeeking,
            duration: duration
        )
        currentTime = safeResumeTime
        pendingResumeTime = safeResumeTime > 0 ? safeResumeTime : nil
        let clampedRate = Self.clampedRate(initialRate)
        desiredRate = clampedRate
        appliedRate = clampedRate
        refreshAttempts = 0
        isRefreshing = false
        publishSnapshot()

        if presentation.stream.isLive {
            fail(.resolver(.liveContentUnsupported))
            return
        }

        if presentation.stream.isExpired(at: now()) {
            beginRefresh(resumeTime: safeResumeTime)
            return
        }

        do {
            try PublicLinkValidator.validate(presentation.stream.playbackURL)
        } catch {
            fail(.service(.invalidURL))
            return
        }

        startLoading(stream: presentation.stream)
    }

    func play() {
        guard currentPresentation != nil else { return }
        if case .failed = derivePhase() {
            return
        }
        if isRefreshing {
            intent = .playing
            publishSnapshot()
            return
        }
        if let stream = currentStream, stream.isExpired(at: now()) {
            intent = .playing
            beginRefresh(resumeTime: currentTime)
            return
        }
        if didEnd {
            guard supportsSeeking, let token = currentToken else {
                return
            }
            didEnd = false
            currentTime = 0
            service.seek(to: 0, token: token)
        }
        intent = .playing
        if isReady, let token = currentToken {
            appliedRate = desiredRate
            service.play(token: token, rate: desiredRate)
        }
        publishSnapshot()
    }

    func pause() {
        guard currentPresentation != nil else { return }
        if case .failed = derivePhase() {
            return
        }
        intent = .paused
        if isReady, let token = currentToken {
            service.pause(token: token)
        }
        publishSnapshot()
    }

    func togglePlayback() {
        guard currentPresentation != nil else { return }
        switch derivePhase() {
        case .idle, .failed:
            return
        case .playing, .buffering:
            pause()
        case .paused, .ended:
            play()
        case .loading:
            if intent == .playing {
                pause()
            } else {
                play()
            }
        }
    }

    func seek(to time: TimeInterval) {
        guard
            currentPresentation != nil,
            supportsSeeking,
            isReady,
            let duration = duration,
            duration > 0,
            time.isFinite
        else {
            return
        }

        let target = min(max(0, time), duration)
        if !isRefreshing, let stream = currentStream, stream.isExpired(at: now()) {
            pendingResumeTime = target
            beginRefresh(resumeTime: target)
            return
        }
        if didEnd {
            didEnd = false
        }
        currentTime = target
        if let token = currentToken {
            service.seek(to: target, token: token)
        }
        publishSnapshot()
    }

    func seek(by delta: TimeInterval) {
        guard delta.isFinite else { return }
        seek(to: currentTime + delta)
    }

    func setRate(_ rate: Double) {
        guard rate.isFinite else { return }
        let clamped = min(max(rate, Self.minimumRate), Self.maximumRate)
        desiredRate = clamped
        if
            isReady,
            intent == .playing,
            lastTimeControlStatus == .playing,
            let token = currentToken
        {
            appliedRate = clamped
            service.setRate(clamped, token: token)
        }
        publishSnapshot()
    }

    func stop() {
        cancelResolveTask()
        currentToken = nil
        service.stop(token: nil)

        currentPresentation = nil
        currentStream = nil
        intent = .paused
        isReady = false
        isBuffering = false
        lastTimeControlStatus = .paused
        didEnd = false
        activeFailure = nil
        duration = nil
        currentTime = 0
        pendingResumeTime = nil
        supportsSeeking = false
        desiredRate = 1.0
        appliedRate = 1.0
        refreshAttempts = 0
        isRefreshing = false
        publishSnapshot()
    }

    private func startLoading(stream: ResolvedStream) {
        guard currentPresentation != nil else { return }
        let token = UUID()
        currentToken = token
        currentStream = stream
        supportsSeeking = stream.supportsSeeking
        isReady = false
        isBuffering = false
        lastTimeControlStatus = .paused
        didEnd = false
        activeFailure = nil
        service.load(url: stream.playbackURL, token: token)
        publishSnapshot()
    }

    private func beginRefresh(resumeTime: TimeInterval) {
        guard currentPresentation != nil else { return }
        guard !didEnd else { return }
        guard !isRefreshing else { return }
        guard refreshAttempts < refreshLimit else {
            fail(.refreshLimitReached)
            return
        }

        let safeResumeTime = resumeTime.isFinite ? max(0, resumeTime) : 0
        isRefreshing = true
        isReady = false
        isBuffering = false
        lastTimeControlStatus = .paused
        activeFailure = nil
        pendingResumeTime = safeResumeTime
        currentTime = safeResumeTime

        let oldToken = currentToken
        currentToken = nil
        if let oldToken = oldToken {
            service.stop(token: oldToken)
        }

        cancelResolveTask()
        let generation = refreshGeneration
        let itemID = currentPresentation?.id
        let target = currentPresentation?.target
        publishSnapshot()

        guard let itemID = itemID, let target = target else { return }
        activeResolveTask = Task { [weak self] in
            guard let self = self else { return }
            await self.performRefresh(
                target: target,
                itemID: itemID,
                generation: generation
            )
        }
    }

    private func performRefresh(
        target: ResolveTarget,
        itemID: UUID,
        generation: UUID
    ) async {
        while refreshAttempts < refreshLimit {
            if Task.isCancelled || !isCurrent(itemID: itemID, generation: generation) {
                return
            }
            refreshAttempts += 1
            publishSnapshot()

            do {
                let stream = try await resolver.resolve(target)
                guard
                    !Task.isCancelled,
                    isCurrent(itemID: itemID, generation: generation)
                else {
                    return
                }

                if stream.isLive {
                    isRefreshing = false
                    fail(.resolver(.liveContentUnsupported))
                    return
                }
                if stream.isExpired(at: now()) {
                    continue
                }
                do {
                    try PublicLinkValidator.validate(stream.playbackURL)
                } catch {
                    isRefreshing = false
                    fail(.service(.invalidURL))
                    return
                }
                isRefreshing = false
                startLoading(stream: stream)
                return
            } catch let error as StreamResolverError {
                guard
                    !Task.isCancelled,
                    isCurrent(itemID: itemID, generation: generation)
                else {
                    return
                }
                if error == .expiredStream {
                    continue
                }
                isRefreshing = false
                if error == .cancelled {
                    fail(.cancelled)
                } else {
                    fail(.resolver(error))
                }
                return
            } catch {
                guard
                    !Task.isCancelled,
                    isCurrent(itemID: itemID, generation: generation)
                else {
                    return
                }
                isRefreshing = false
                fail(.resolver(.requestFailed))
                return
            }
        }

        guard !Task.isCancelled, isCurrent(itemID: itemID, generation: generation) else {
            return
        }
        isRefreshing = false
        fail(.refreshLimitReached)
    }

    private func handleServiceEvent(_ event: PlaybackServiceEvent) {
        guard let currentToken = currentToken else { return }
        switch event {
        case .ready(let token, let duration):
            guard token == currentToken else { return }
            handleReady(duration: duration)
        case .durationChanged(let token, let duration):
            guard token == currentToken else { return }
            handleDurationChanged(duration)
        case .timeControlStatusChanged(let token, let status):
            guard token == currentToken else { return }
            handleTimeControlStatus(status)
        case .timeUpdated(let token, let time):
            guard token == currentToken else { return }
            handleTimeUpdated(time)
        case .bufferingChanged(let token, let isBuffering):
            guard token == currentToken else { return }
            self.isBuffering = isBuffering
            publishSnapshot()
        case .ended(let token):
            guard token == currentToken else { return }
            handleEnded()
        case .failed(let token, let error):
            guard token == currentToken else { return }
            handleServiceFailure(error)
        }
    }

    private func handleReady(duration reportedDuration: TimeInterval?) {
        guard currentPresentation != nil, currentStream != nil else { return }
        if let reported = normalizedDuration(reportedDuration) {
            duration = reported
        }
        isReady = true
        isBuffering = false
        lastTimeControlStatus = .paused
        activeFailure = nil

        let resumeTime = pendingResumeTime ?? 0
        pendingResumeTime = nil
        if
            supportsSeeking,
            resumeTime > 0,
            let duration = duration,
            duration > 0
        {
            let target = min(max(0, resumeTime), duration)
            currentTime = target
            if let token = currentToken {
                service.seek(to: target, token: token)
            }
        } else {
            currentTime = 0
        }

        if intent == .playing, let token = currentToken {
            appliedRate = desiredRate
            service.play(token: token, rate: desiredRate)
        }
        publishSnapshot()
    }

    private func handleDurationChanged(_ reportedDuration: TimeInterval?) {
        guard let reported = normalizedDuration(reportedDuration) else { return }
        duration = reported
        currentTime = clampTime(currentTime)
        publishSnapshot()
    }

    private func handleTimeControlStatus(_ status: PlaybackTimeControlStatus) {
        lastTimeControlStatus = status
        switch status {
        case .playing:
            isBuffering = false
            if isReady, intent == .playing, !didEnd {
                if let token = currentToken, appliedRate != desiredRate {
                    appliedRate = desiredRate
                    service.setRate(desiredRate, token: token)
                }
                refreshAttempts = 0
            }
        case .waitingToPlay:
            if intent == .playing {
                isBuffering = true
            }
        case .paused:
            break
        }
        publishSnapshot()
    }

    private func handleTimeUpdated(_ time: TimeInterval) {
        guard currentPresentation != nil, !didEnd, time.isFinite else { return }
        currentTime = clampTime(time)
        if
            !isRefreshing,
            let stream = currentStream,
            stream.isExpired(at: now())
        {
            beginRefresh(resumeTime: currentTime)
            return
        }
        publishSnapshot()
    }

    private func handleEnded() {
        didEnd = true
        intent = .paused
        isBuffering = false
        lastTimeControlStatus = .paused
        if let duration = duration {
            currentTime = duration
        }
        publishSnapshot()
    }

    private func handleServiceFailure(_ error: PlaybackServiceError) {
        if
            error != .invalidURL,
            !isRefreshing,
            let stream = currentStream,
            stream.isExpired(at: now())
        {
            beginRefresh(resumeTime: currentTime)
            return
        }
        fail(.service(error))
    }

    private func fail(_ failure: PlaybackFailure) {
        guard currentPresentation != nil else { return }
        activeFailure = failure
        isRefreshing = false
        isReady = false
        isBuffering = false
        pendingResumeTime = nil

        let token = currentToken
        currentToken = nil
        if let token = token {
            service.stop(token: token)
        }
        publishSnapshot()
    }

    private func cancelResolveTask() {
        activeResolveTask?.cancel()
        activeResolveTask = nil
        refreshGeneration = UUID()
    }

    private func isCurrent(itemID: UUID, generation: UUID) -> Bool {
        currentPresentation?.id == itemID && refreshGeneration == generation
    }

    private func normalizedDuration(_ value: TimeInterval?) -> TimeInterval? {
        guard let value = value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private static func clampedRate(_ rate: Double) -> Double {
        guard rate.isFinite else { return 1.0 }
        return min(max(rate, minimumRate), maximumRate)
    }

    private func normalizedResumeTime(
        _ value: TimeInterval?,
        supportsSeeking: Bool,
        duration: TimeInterval?
    ) -> TimeInterval {
        guard supportsSeeking, let value = value, value.isFinite, value > 0 else {
            return 0
        }
        if let duration = duration, duration > 0 {
            return min(value, duration)
        }
        return value
    }

    private func clampTime(_ time: TimeInterval) -> TimeInterval {
        let nonNegative = max(0, time)
        guard let duration = duration, duration > 0 else {
            return nonNegative
        }
        return min(nonNegative, duration)
    }

    private func derivePhase() -> PlaybackPhase {
        if let activeFailure = activeFailure {
            return .failed(activeFailure)
        }
        if didEnd {
            return .ended
        }
        if !isReady {
            return .loading
        }
        if intent == .paused {
            return .paused
        }
        if isBuffering || lastTimeControlStatus != .playing {
            return .buffering
        }
        return .playing
    }

    private func publishSnapshot() {
        snapshot = makeSnapshot()
    }

    private func makeSnapshot() -> PlaybackSnapshot {
        guard let presentation = currentPresentation else {
            return .idle
        }
        return PlaybackSnapshot(
            itemID: presentation.id,
            title: presentation.title,
            phase: derivePhase(),
            currentTime: currentTime,
            duration: duration,
            rate: desiredRate,
            supportsSeeking: supportsSeeking,
            refreshAttempts: refreshAttempts
        )
    }
}
