import Foundation

enum PlaybackTimeControlStatus: Equatable, Sendable {
    case paused
    case waitingToPlay
    case playing
}

enum PlaybackServiceError: Error, Equatable, Sendable {
    case invalidURL
    case itemFailed
    case failedToPlayToEnd
    case unknown

    var displayMessage: String {
        switch self {
        case .invalidURL:
            return "播放链接无效"
        case .itemFailed, .failedToPlayToEnd, .unknown:
            return "播放失败，请稍后重试"
        }
    }
}

enum PlaybackServiceEvent: Equatable, Sendable {
    case ready(token: UUID, duration: TimeInterval?)
    case durationChanged(token: UUID, duration: TimeInterval?)
    case timeControlStatusChanged(token: UUID, status: PlaybackTimeControlStatus)
    case timeUpdated(token: UUID, time: TimeInterval)
    case bufferingChanged(token: UUID, isBuffering: Bool)
    case ended(token: UUID)
    case failed(token: UUID, error: PlaybackServiceError)
}

@MainActor
protocol PlaybackService: AnyObject {
    var onEvent: (@MainActor (PlaybackServiceEvent) -> Void)? { get set }

    func load(url: URL, token: UUID)
    func play(token: UUID, rate: Double)
    func pause(token: UUID)
    func seek(to time: TimeInterval, token: UUID)
    func setRate(_ rate: Double, token: UUID)
    func stop(token: UUID?)
}
