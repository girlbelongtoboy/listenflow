import Foundation

@MainActor
final class InMemoryRemoteCommandController: RemoteCommandControlling {
    private(set) var isRegistered = false
    private(set) var registerCallCount = 0
    private(set) var unregisterCallCount = 0
    private(set) var capabilitiesHistory: [RemoteCommandCapabilities] = []
    private(set) var capabilities: RemoteCommandCapabilities = .none

    var onRegister: (@MainActor () -> Void)?

    private var handler: (@MainActor (RemoteCommand) -> Bool)?

    func register(handler: @escaping @MainActor (RemoteCommand) -> Bool) {
        registerCallCount += 1
        guard !isRegistered else { return }
        isRegistered = true
        self.handler = handler
        onRegister?()
    }

    func unregister() {
        unregisterCallCount += 1
        guard isRegistered else { return }
        isRegistered = false
        handler = nil
    }

    func updateCapabilities(_ capabilities: RemoteCommandCapabilities) {
        self.capabilities = capabilities
        capabilitiesHistory.append(capabilities)
    }

    func send(_ command: RemoteCommand) -> Bool {
        guard let handler = handler else { return false }
        return handler(command)
    }
}
