import AVFoundation
import Foundation

@MainActor
final class AVPlayerPlaybackService: PlaybackService {
    var onEvent: (@MainActor (PlaybackServiceEvent) -> Void)?

    private let player = AVPlayer()
    private var currentToken: UUID?
    private var currentItem: AVPlayerItem?
    private var playerStatusObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    private var itemDurationObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var bufferEmptyObservation: NSKeyValueObservation?
    private var likelyToKeepUpObservation: NSKeyValueObservation?
    private var periodicTimeObserver: Any?
    private var notificationTokens: [NSObjectProtocol] = []
    private var didReportFailure = false

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        player.actionAtItemEnd = .pause
    }

    deinit {
        playerStatusObservation?.invalidate()
        itemStatusObservation?.invalidate()
        itemDurationObservation?.invalidate()
        timeControlObservation?.invalidate()
        bufferEmptyObservation?.invalidate()
        likelyToKeepUpObservation?.invalidate()
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        if let observer = periodicTimeObserver {
            player.removeTimeObserver(observer)
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func load(url: URL, token: UUID) {
        teardown()
        guard
            let scheme = url.scheme?.lowercased(),
            scheme == "https",
            let host = url.host,
            !host.isEmpty
        else {
            currentToken = token
            emit(.failed(token: token, error: .invalidURL))
            return
        }

        let item = AVPlayerItem(url: url)
        currentToken = token
        currentItem = item
        didReportFailure = false
        observePlayer(token: token)
        observeItem(item, token: token)
        addNotificationObservers(for: item, token: token)
        addPeriodicObserver(token: token)
        player.replaceCurrentItem(with: item)
    }

    func play(token: UUID, rate: Double) {
        guard currentToken == token else { return }
        player.playImmediately(atRate: Float(clampRate(rate)))
    }

    func pause(token: UUID) {
        guard currentToken == token else { return }
        player.pause()
    }

    func seek(to time: TimeInterval, token: UUID) {
        guard currentToken == token, time.isFinite else { return }
        let clamped = max(0, time)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard finished else { return }
            Task { @MainActor [weak self] in
                guard let self = self, self.currentToken == token else { return }
                self.emit(.timeUpdated(token: token, time: clamped))
            }
        }
    }

    func setRate(_ rate: Double, token: UUID) {
        guard currentToken == token, player.timeControlStatus == .playing else { return }
        player.rate = Float(clampRate(rate))
    }

    func stop(token: UUID?) {
        if let token = token, currentToken != token {
            return
        }
        teardown()
    }

    private func observePlayer(token: UUID) {
        playerStatusObservation = player.observe(\.status, options: [.new]) { [weak self] player, _ in
            let isFailed = player.status == .failed
            Task { @MainActor [weak self] in
                self?.handlePlayerStatus(isFailed: isFailed, token: token)
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor [weak self] in
                self?.handleTimeControlStatus(status, token: token)
            }
        }
    }

    private func observeItem(_ item: AVPlayerItem, token: UUID) {
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let duration = AVPlayerPlaybackService.validDuration(item.duration)
            let itemID = ObjectIdentifier(item)
            Task { @MainActor [weak self] in
                self?.handleItemStatus(
                    status,
                    duration: duration,
                    itemID: itemID,
                    token: token
                )
            }
        }

        itemDurationObservation = item.observe(\.duration, options: [.new]) { [weak self] item, _ in
            let duration = AVPlayerPlaybackService.validDuration(item.duration)
            let itemID = ObjectIdentifier(item)
            Task { @MainActor [weak self] in
                self?.handleDurationChanged(duration, itemID: itemID, token: token)
            }
        }

        bufferEmptyObservation = item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] item, _ in
            let isEmpty = item.isPlaybackBufferEmpty
            let itemID = ObjectIdentifier(item)
            Task { @MainActor [weak self] in
                self?.handleBufferEmpty(isEmpty, itemID: itemID, token: token)
            }
        }

        likelyToKeepUpObservation = item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] item, _ in
            let isLikely = item.isPlaybackLikelyToKeepUp
            let itemID = ObjectIdentifier(item)
            Task { @MainActor [weak self] in
                self?.handleLikelyToKeepUp(isLikely, itemID: itemID, token: token)
            }
        }
    }

    private func addNotificationObservers(for item: AVPlayerItem, token: UUID) {
        let center = NotificationCenter.default
        let itemID = ObjectIdentifier(item)

        notificationTokens.append(
            center.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleEnded(itemID: itemID, token: token)
                }
            }
        )

        notificationTokens.append(
            center.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleFailedToPlayToEnd(itemID: itemID, token: token)
                }
            }
        )

        notificationTokens.append(
            center.addObserver(
                forName: .AVPlayerItemPlaybackStalled,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleStalled(itemID: itemID, token: token)
                }
            }
        )
    }

    private func addPeriodicObserver(token: UUID) {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        periodicTimeObserver = player.addPeriodicTimeObserver(
            forInterval: interval,
            queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                self?.handlePeriodicTime(seconds, token: token)
            }
        }
    }

    private func handlePlayerStatus(isFailed: Bool, token: UUID) {
        guard currentToken == token else { return }
        if isFailed {
            reportFailure(.unknown, token: token)
        }
    }

    private func handleItemStatus(
        _ status: AVPlayerItem.Status,
        duration: TimeInterval?,
        itemID: ObjectIdentifier,
        token: UUID
    ) {
        guard currentToken == token, currentItemID == itemID else { return }
        switch status {
        case .readyToPlay:
            emit(.ready(token: token, duration: duration))
        case .failed:
            reportFailure(.itemFailed, token: token)
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    private func handleDurationChanged(
        _ duration: TimeInterval?,
        itemID: ObjectIdentifier,
        token: UUID
    ) {
        guard currentToken == token, currentItemID == itemID else { return }
        emit(.durationChanged(token: token, duration: duration))
    }

    private func handleBufferEmpty(_ isEmpty: Bool, itemID: ObjectIdentifier, token: UUID) {
        guard currentToken == token, currentItemID == itemID else { return }
        if isEmpty {
            emit(.bufferingChanged(token: token, isBuffering: true))
        }
    }

    private func handleLikelyToKeepUp(_ isLikely: Bool, itemID: ObjectIdentifier, token: UUID) {
        guard currentToken == token, currentItemID == itemID else { return }
        if isLikely {
            emit(.bufferingChanged(token: token, isBuffering: false))
        }
    }

    private func handleTimeControlStatus(_ status: AVPlayer.TimeControlStatus, token: UUID) {
        guard currentToken == token else { return }
        let mapped: PlaybackTimeControlStatus
        switch status {
        case .paused:
            mapped = .paused
        case .waitingToPlayAtSpecifiedRate:
            mapped = .waitingToPlay
        case .playing:
            mapped = .playing
        @unknown default:
            mapped = .paused
        }
        emit(.timeControlStatusChanged(token: token, status: mapped))
    }

    private func handlePeriodicTime(_ seconds: TimeInterval, token: UUID) {
        guard currentToken == token, seconds.isFinite else { return }
        emit(.timeUpdated(token: token, time: max(0, seconds)))
    }

    private func handleEnded(itemID: ObjectIdentifier, token: UUID) {
        guard currentToken == token, currentItemID == itemID else { return }
        emit(.ended(token: token))
    }

    private func handleFailedToPlayToEnd(itemID: ObjectIdentifier, token: UUID) {
        guard currentToken == token, currentItemID == itemID else { return }
        reportFailure(.failedToPlayToEnd, token: token)
    }

    private func handleStalled(itemID: ObjectIdentifier, token: UUID) {
        guard currentToken == token, currentItemID == itemID else { return }
        emit(.bufferingChanged(token: token, isBuffering: true))
    }

    private var currentItemID: ObjectIdentifier? {
        currentItem.map(ObjectIdentifier.init)
    }

    private func reportFailure(_ error: PlaybackServiceError, token: UUID) {
        guard currentToken == token, !didReportFailure else { return }
        didReportFailure = true
        emit(.failed(token: token, error: error))
    }

    private func emit(_ event: PlaybackServiceEvent) {
        onEvent?(event)
    }

    private func clampRate(_ rate: Double) -> Double {
        guard rate.isFinite else { return 1.0 }
        return min(max(rate, 0.5), 2.0)
    }

    private func teardown() {
        currentToken = nil
        player.pause()
        if let observer = periodicTimeObserver {
            player.removeTimeObserver(observer)
            periodicTimeObserver = nil
        }
        playerStatusObservation?.invalidate()
        playerStatusObservation = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        itemDurationObservation?.invalidate()
        itemDurationObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        bufferEmptyObservation?.invalidate()
        bufferEmptyObservation = nil
        likelyToKeepUpObservation?.invalidate()
        likelyToKeepUpObservation = nil
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens.removeAll()
        player.replaceCurrentItem(with: nil)
        currentItem = nil
        didReportFailure = false
    }

    private nonisolated static func validDuration(_ time: CMTime) -> TimeInterval? {
        guard time.isValid, time.isNumeric else { return nil }
        let seconds = time.seconds
        guard seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }
}
