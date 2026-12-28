import Combine
import Foundation

@MainActor
protocol PlaybackControlling: AnyObject {
    var isAvailable: Bool { get }
    var snapshot: PlaybackSnapshot { get }
    var snapshotPublisher: AnyPublisher<PlaybackSnapshot, Never> { get }
    var seekStep: TimeInterval { get }

    func load(_ presentation: PlayerPresentation)
    func load(
        _ presentation: PlayerPresentation,
        resumeTime: TimeInterval?,
        initialRate: Double
    )
    func play()
    func pause()
    func togglePlayback()
    func seek(to time: TimeInterval)
    func seek(by delta: TimeInterval)
    func setRate(_ rate: Double)
    func stop()
}
