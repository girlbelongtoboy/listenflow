import Combine
import Foundation

@MainActor
final class PlaceholderPlaybackController: PlaybackControlling {
    var isAvailable: Bool { false }

    var snapshot: PlaybackSnapshot { .idle }

    var snapshotPublisher: AnyPublisher<PlaybackSnapshot, Never> {
        Empty<PlaybackSnapshot, Never>().eraseToAnyPublisher()
    }

    var seekStep: TimeInterval { PlaybackPreferences.defaultSeekStep }

    func load(_ presentation: PlayerPresentation) {}

    func load(
        _ presentation: PlayerPresentation,
        resumeTime: TimeInterval?,
        initialRate: Double
    ) {}

    func play() {}

    func pause() {}

    func togglePlayback() {}

    func seek(to time: TimeInterval) {}

    func seek(by delta: TimeInterval) {}

    func setRate(_ rate: Double) {}

    func stop() {}
}
