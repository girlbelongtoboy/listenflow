import Combine
import Foundation

@MainActor
final class InMemoryAudioSessionController: AudioSessionControlling {
    private let subject = PassthroughSubject<AudioSessionEvent, Never>()

    var events: AnyPublisher<AudioSessionEvent, Never> {
        subject.eraseToAnyPublisher()
    }

    private(set) var isActive = false
    private(set) var activateCalls = 0
    private(set) var deactivateCalls = 0
    var activateResult = true
    var onActivate: (@MainActor () -> Void)?

    @discardableResult
    func activateForPlayback() -> Bool {
        activateCalls += 1
        guard activateResult else { return false }
        isActive = true
        onActivate?()
        return true
    }

    func deactivate() {
        deactivateCalls += 1
        isActive = false
    }

    func send(_ event: AudioSessionEvent) {
        subject.send(event)
    }
}
