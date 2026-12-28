import AVFoundation
import Combine
import Foundation

@MainActor
final class AVAudioSessionControlling: AudioSessionControlling {
    private let session: AVAudioSession
    private let subject = PassthroughSubject<AudioSessionEvent, Never>()
    private var cancellables: Set<AnyCancellable> = []
    private var isCategoryConfigured = false
    private(set) var isActive = false

    var events: AnyPublisher<AudioSessionEvent, Never> {
        subject.eraseToAnyPublisher()
    }

    init(session: AVAudioSession) {
        self.session = session
        observeNotifications()
    }

    convenience init() {
        self.init(session: AVAudioSession.sharedInstance())
    }

    @discardableResult
    func activateForPlayback() -> Bool {
        do {
            if !isCategoryConfigured {
                try session.setCategory(.playback, mode: .default, options: [])
                isCategoryConfigured = true
            }
            if !isActive {
                try session.setActive(true)
                isActive = true
            }
            return true
        } catch {
            return false
        }
    }

    func deactivate() {
        guard isActive else { return }
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            // Deactivation failure leaves the session inactive for system cleanup.
        }
        isActive = false
    }

    private func observeNotifications() {
        let center = NotificationCenter.default
        center.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    _ = self?.handleInterruption(notification)
                }
            }
            .store(in: &cancellables)

        center.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    _ = self?.handleRouteChange(notification)
                }
            }
            .store(in: &cancellables)
    }

    private func handleInterruption(_ notification: Notification) {
        guard
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: rawType)
        else {
            return
        }

        switch type {
        case .began:
            isActive = false
            subject.send(.interruptionBegan)
        case .ended:
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            subject.send(.interruptionEnded(shouldResume: options.contains(.shouldResume)))
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ notification: Notification) {
        guard
            let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason)
        else {
            return
        }

        if reason == .oldDeviceUnavailable {
            subject.send(.routeChanged(.oldDeviceUnavailable))
        }
    }
}
