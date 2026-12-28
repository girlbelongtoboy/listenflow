import Combine
import Foundation

@MainActor
final class PlayerViewModel: ObservableObject {
    @Published private(set) var snapshot: PlaybackSnapshot

    private let presentation: PlayerPresentation
    private let controller: any PlaybackControlling
    private let startsPlayback: Bool
    private var cancellable: AnyCancellable?
    private var isObserving = false
    private var hasRequestedLoad = false

    init(
        presentation: PlayerPresentation,
        controller: any PlaybackControlling,
        startsPlayback: Bool = true
    ) {
        self.presentation = presentation
        self.controller = controller
        self.startsPlayback = startsPlayback
        self.snapshot = controller.snapshot
    }

    var seekStep: TimeInterval {
        controller.seekStep
    }

    var isAvailable: Bool {
        controller.isAvailable
    }

    func start() {
        if !isObserving {
            isObserving = true
            cancellable = controller.snapshotPublisher
                .sink { [weak self] snapshot in
                    self?.snapshot = snapshot
                }
        }
        if startsPlayback, !hasRequestedLoad {
            hasRequestedLoad = true
            controller.load(presentation)
        }
        snapshot = controller.snapshot
    }

    func detach() {
        isObserving = false
        cancellable?.cancel()
        cancellable = nil
    }

    func togglePlayback() {
        controller.togglePlayback()
    }

    func seek(to time: TimeInterval) {
        controller.seek(to: time)
    }

    func seek(by delta: TimeInterval) {
        controller.seek(by: delta)
    }

    func setRate(_ rate: Double) {
        controller.setRate(rate)
    }
}
