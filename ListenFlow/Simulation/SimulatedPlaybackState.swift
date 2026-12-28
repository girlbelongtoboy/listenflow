import Foundation

struct SimulatedPlaybackState: Equatable, Sendable {
    static let minimumRate = 0.5
    static let maximumRate = 2.0

    let duration: TimeInterval
    let supportsSeeking: Bool
    var currentTime: TimeInterval
    var rate: Double
    var isPlaying: Bool

    init(duration: TimeInterval, supportsSeeking: Bool) {
        self.duration = max(0, duration)
        self.supportsSeeking = supportsSeeking
        self.currentTime = 0
        self.rate = 1.0
        self.isPlaying = false
    }

    mutating func togglePlayback() {
        isPlaying.toggle()
    }

    mutating func setRate(_ rate: Double) {
        self.rate = min(max(rate, Self.minimumRate), Self.maximumRate)
    }

    mutating func seek(to time: TimeInterval) {
        guard supportsSeeking else {
            return
        }
        currentTime = min(max(time, 0), duration)
    }

    mutating func seek(by delta: TimeInterval) {
        guard supportsSeeking else {
            return
        }
        seek(to: currentTime + delta)
    }
}
