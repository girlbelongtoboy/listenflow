import Foundation

struct PlaybackPreferences: Equatable, Sendable {
    static let minimumRate = 0.5
    static let maximumRate = 2.0
    static let defaultRate = 1.0
    static let defaultSeekStep: TimeInterval = 15

    let playbackRate: Double
    let seekStep: TimeInterval

    init(
        playbackRate: Double = PlaybackPreferences.defaultRate,
        seekStep: TimeInterval = PlaybackPreferences.defaultSeekStep
    ) {
        self.playbackRate = Self.clampedRate(playbackRate)
        self.seekStep = Self.normalizedSeekStep(seekStep)
    }

    static let standard = PlaybackPreferences()

    static func clampedRate(_ rate: Double) -> Double {
        guard rate.isFinite else { return defaultRate }
        return min(max(rate, minimumRate), maximumRate)
    }

    static func normalizedSeekStep(_ step: TimeInterval) -> TimeInterval {
        guard step.isFinite, step > 0 else { return defaultSeekStep }
        return step
    }
}
