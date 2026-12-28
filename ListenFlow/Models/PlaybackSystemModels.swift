import Foundation

enum AudioSessionRouteChange: Equatable, Sendable {
    case oldDeviceUnavailable
}

enum AudioSessionEvent: Equatable, Sendable {
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case routeChanged(AudioSessionRouteChange)
}

enum RemoteCommand: Equatable, Sendable {
    case play
    case pause
    case togglePlayPause
    case seekForward
    case seekBackward
    case changePlaybackPosition(TimeInterval)
}

struct RemoteCommandCapabilities: Equatable, Sendable {
    let canPlay: Bool
    let canPause: Bool
    let canTogglePlayPause: Bool
    let canSeekForward: Bool
    let canSeekBackward: Bool
    let canChangePlaybackPosition: Bool

    static let none = RemoteCommandCapabilities(
        canPlay: false,
        canPause: false,
        canTogglePlayPause: false,
        canSeekForward: false,
        canSeekBackward: false,
        canChangePlaybackPosition: false
    )
}

enum NowPlayingPlaybackState: Equatable, Sendable {
    case playing
    case paused
    case stopped
}

struct NowPlayingState: Equatable, Sendable {
    let title: String?
    let duration: TimeInterval?
    let elapsedTime: TimeInterval
    let playbackRate: Double
    let playbackState: NowPlayingPlaybackState
}
