import Foundation

@MainActor
final class InMemoryNowPlayingController: NowPlayingControlling {
    private(set) var updates: [NowPlayingState] = []
    private(set) var clearCallCount = 0
    private(set) var currentState: NowPlayingState?

    func update(_ state: NowPlayingState) {
        updates.append(state)
        currentState = state
    }

    func clear() {
        clearCallCount += 1
        currentState = nil
    }
}
