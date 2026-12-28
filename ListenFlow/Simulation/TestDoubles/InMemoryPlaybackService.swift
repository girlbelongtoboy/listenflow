import Foundation

@MainActor
final class InMemoryPlaybackService: PlaybackService {
    struct LoadCall: Equatable {
        let url: URL
        let token: UUID
    }

    struct PlayCall: Equatable {
        let token: UUID
        let rate: Double
    }

    struct SeekCall: Equatable {
        let token: UUID
        let time: TimeInterval
    }

    struct RateCall: Equatable {
        let token: UUID
        let rate: Double
    }

    struct StopCall: Equatable {
        let token: UUID?
    }

    var onEvent: (@MainActor (PlaybackServiceEvent) -> Void)?

    private(set) var loadCalls: [LoadCall] = []
    private(set) var playCalls: [PlayCall] = []
    private(set) var pauseCalls: [UUID] = []
    private(set) var seekCalls: [SeekCall] = []
    private(set) var rateCalls: [RateCall] = []
    private(set) var stopCalls: [StopCall] = []

    func load(url: URL, token: UUID) {
        loadCalls.append(LoadCall(url: url, token: token))
    }

    func play(token: UUID, rate: Double) {
        playCalls.append(PlayCall(token: token, rate: rate))
    }

    func pause(token: UUID) {
        pauseCalls.append(token)
    }

    func seek(to time: TimeInterval, token: UUID) {
        seekCalls.append(SeekCall(token: token, time: time))
    }

    func setRate(_ rate: Double, token: UUID) {
        rateCalls.append(RateCall(token: token, rate: rate))
    }

    func stop(token: UUID?) {
        stopCalls.append(StopCall(token: token))
    }

    func emit(_ event: PlaybackServiceEvent) {
        onEvent?(event)
    }
}
