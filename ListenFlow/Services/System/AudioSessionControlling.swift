import Combine
import Foundation

@MainActor
protocol AudioSessionControlling: AnyObject {
    var events: AnyPublisher<AudioSessionEvent, Never> { get }
    var isActive: Bool { get }

    @discardableResult
    func activateForPlayback() -> Bool
    func deactivate()
}
