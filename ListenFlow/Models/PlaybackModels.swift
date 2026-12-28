import Foundation

enum PlaybackPhase: Equatable, Sendable {
    case idle
    case loading
    case buffering
    case playing
    case paused
    case ended
    case failed(PlaybackFailure)
}

enum PlaybackFailure: Error, Equatable, Sendable {
    case resolver(StreamResolverError)
    case refreshLimitReached
    case service(PlaybackServiceError)
    case cancelled

    var displayMessage: String {
        switch self {
        case .resolver(let error):
            return error.displayMessage
        case .refreshLimitReached:
            return "播放链接已过期，请重新尝试"
        case .service(let error):
            return error.displayMessage
        case .cancelled:
            return "已取消"
        }
    }
}

struct PlaybackSnapshot: Equatable, Sendable {
    let itemID: UUID?
    let title: String?
    let phase: PlaybackPhase
    let currentTime: TimeInterval
    let duration: TimeInterval?
    let rate: Double
    let supportsSeeking: Bool
    let refreshAttempts: Int

    static let idle = PlaybackSnapshot(
        itemID: nil,
        title: nil,
        phase: .idle,
        currentTime: 0,
        duration: nil,
        rate: 1.0,
        supportsSeeking: false,
        refreshAttempts: 0
    )
}
