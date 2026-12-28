import Foundation
import MediaPlayer

@MainActor
final class MPNowPlayingControlling: NowPlayingControlling {
    private let infoCenter: MPNowPlayingInfoCenter

    init(infoCenter: MPNowPlayingInfoCenter) {
        self.infoCenter = infoCenter
    }

    convenience init() {
        self.init(infoCenter: MPNowPlayingInfoCenter.default())
    }

    func update(_ state: NowPlayingState) {
        var info: [String: Any] = [:]

        if let title = state.title {
            info[MPMediaItemPropertyTitle] = title
        }

        if let duration = state.duration, duration.isFinite, duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }

        let elapsed = state.elapsedTime.isFinite ? max(0, state.elapsedTime) : 0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed

        let playbackRate: Double
        if state.playbackState == .playing, state.playbackRate.isFinite {
            playbackRate = state.playbackRate
        } else {
            playbackRate = 0
        }
        info[MPNowPlayingInfoPropertyPlaybackRate] = playbackRate

        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = makePlaybackState(from: state.playbackState)
    }

    func clear() {
        infoCenter.nowPlayingInfo = nil
        infoCenter.playbackState = .stopped
    }

    private func makePlaybackState(
        from state: NowPlayingPlaybackState
    ) -> MPNowPlayingPlaybackState {
        switch state {
        case .playing:
            return .playing
        case .paused:
            return .paused
        case .stopped:
            return .stopped
        }
    }
}
